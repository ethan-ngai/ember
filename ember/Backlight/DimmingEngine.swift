import Foundation

/// Runs a `DutyHolder` in real time and hands the backlight back to macOS when it stops.
///
/// All hardware access happens on one queue; the public methods return immediately.
nonisolated final class DimmingEngine: @unchecked Sendable {
    enum Event: Equatable, Sendable {
        /// The dimmest duty macOS holds by itself, for `init` next time.
        case measuredFloor(duty: Double)
        case holding(duty: Int, floorDuty: Int)
        /// Another app or a system control set the brightness, and the engine let go.
        case overridden(brightness: Double)
    }

    /// Why the keys are dark although a level is being held.
    enum DarkReason { case displayAsleep, idle }

    private let backlight: KeyboardBacklight
    private let onEvent: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "com.ethanngai.ember.dimming", qos: .userInteractive)
    private let timer: DispatchSourceTimer

    private var depth: Double?
    private var floorDuty: Double?
    private var holder: DutyHolder?
    private var darkReasons: Set<DarkReason> = []
    private var activity: NSObjectProtocol?

    /// - Parameter floorDuty: from an earlier `measuredFloor`. Measuring lights the keys at the floor for
    ///   half a second, so it is worth remembering.
    init(backlight: KeyboardBacklight, floorDuty: Double?, onEvent: @escaping @Sendable (Event) -> Void) {
        self.backlight = backlight
        self.floorDuty = floorDuty
        self.onEvent = onEvent
        timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.setEventHandler { [weak self] in self?.run() }
        timer.schedule(deadline: .distantFuture)
        timer.activate()
    }

    /// Holds a level below the macOS minimum; `depth` 0 is the dimmest, 1 just under the minimum.
    func hold(depth: Double) {
        queue.async { [self] in
            if self.depth == nil { claim() }
            self.depth = depth
            if let floorDuty, var holder {
                let duty = DutyScale.duty(forDepth: depth, floorDuty: Int(floorDuty.rounded()))
                guard duty != holder.target else { return }
                holder.retarget(duty, now: Self.now)
                self.holder = holder
                onEvent(.holding(duty: duty, floorDuty: Int(floorDuty.rounded())))
            }
            run()
        }
    }

    /// Stops holding and fades to a brightness macOS maintains by itself.
    func release(to brightness: Double) {
        queue.async { [self] in finish(brightness) }
    }

    /// `release(to:)` for app termination, when there is no later.
    func releaseAndWait(to brightness: Double) {
        queue.sync { finish(brightness) }
    }

    /// Goes dark and fully idle for as long as there is a reason, then picks the level up again.
    func setDark(_ isDark: Bool, because reason: DarkReason) {
        queue.async { [self] in
            let wasDark = !darkReasons.isEmpty
            if isDark { darkReasons.insert(reason) } else { darkReasons.remove(reason) }
            guard depth != nil, wasDark == darkReasons.isEmpty else { return }
            if !wasDark {
                timer.schedule(deadline: .distantFuture)
                holder = nil
                fadeOut(commit: false)
            } else {
                run()
            }
        }
    }

    // MARK: - Queue-confined

    private static var now: TimeInterval {
        TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1e9
    }

    private func run() {
        guard let depth, darkReasons.isEmpty else { return }
        if holder == nil {
            if floorDuty == nil, let measured = DutyHolder.measureFloorDuty(of: backlight) {
                floorDuty = measured
                onEvent(.measuredFloor(duty: measured))
            }
            guard let floorDuty else {
                schedule(at: Self.now + 1)
                return
            }
            let duty = DutyScale.duty(forDepth: depth, floorDuty: Int(floorDuty.rounded()))
            holder = DutyHolder(backlight: backlight, floorDuty: floorDuty, target: duty, now: Self.now)
            onEvent(.holding(duty: duty, floorDuty: Int(floorDuty.rounded())))
        }

        switch holder?.tick(now: Self.now) {
        case .wake(let date):
            schedule(at: date)
        case .overridden(let brightness):
            yield(to: brightness)
        case nil:
            break
        }
    }

    private func yieldIfOverridden() {
        // Ember wrote "off" for idle keys itself, so any other brightness is a choice. Not so while the display
        // sleeps: the daemon applies levels of its own around that.
        if depth != nil, darkReasons == [.idle], let brightness = backlight.brightness,
           brightness > 0, !DutyHolder.isOwn(brightness) {
            return yield(to: brightness)
        }
        guard let brightness = holder?.overridingBrightness(now: Self.now) else { return }
        yield(to: brightness)
    }

    private func yield(to brightness: Double) {
        finish(brightness)
        onEvent(.overridden(brightness: brightness))
    }

    private func claim() {
        backlight.setIdleDimmingSuspended(true)
        // Watching for changes instead of polling lets the process sleep between reversals.
        backlight.observeBrightness { [weak self] brightness in
            guard let self, brightness > 0, !DutyHolder.isOwn(brightness) else { return }
            queue.async { self.yieldIfOverridden() }
        }
        // App Nap would delay the reversals enough to let the level drift.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Holding the keyboard backlight below its minimum"
        )
    }

    private func unclaim() {
        depth = nil
        holder = nil
        timer.schedule(deadline: .distantFuture)
        backlight.observeBrightness(nil)
        backlight.setIdleDimmingSuspended(false)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func finish(_ brightness: Double) {
        if depth != nil, brightness == 0 {
            fadeOut(commit: true)
        } else {
            backlight.fade(to: brightness, milliseconds: 250, commit: true)
        }
        if depth != nil { unclaim() }
    }

    private func fadeOut(commit: Bool) {
        // The holder's last write may have been "off" already, and the daemon ignores repeats.
        backlight.fade(to: DutyHolder.floorBrightnesses[0], milliseconds: Int(UInt16.max), commit: false)
        usleep(50_000)
        backlight.fade(to: 0, milliseconds: 250, commit: commit)
    }

    private func schedule(at date: TimeInterval) {
        timer.schedule(deadline: .now() + max(date - Self.now, 0), leeway: .milliseconds(1))
    }
}

/// Maps a perceptual 0...1 depth to the duties below the macOS floor.
nonisolated enum DutyScale {
    /// Eyes respond to ratios, but the lowest duties are whole-number steps; this curve starts with
    /// single ticks and becomes geometric: 1, 2, 3, 5, 7, 10, 14, 20, 27, 38, 53.
    static func duty(forDepth depth: Double, floorDuty: Int) -> Int {
        let steepness = 3.2
        let curve = (exp(steepness * min(max(depth, 0), 1)) - 1) / (exp(steepness) - 1)
        return 1 + Int((curve * Double(max(floorDuty - 2, 0))).rounded())
    }
}
