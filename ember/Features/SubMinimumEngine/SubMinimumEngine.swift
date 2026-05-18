import Foundation

/// Maintains below-minimum keyboard illumination by repeatedly entering CoreBrightness' off animation.
final class SubMinimumEngine {
    private let controller: KeyboardBrightnessBackend
    private let engineQueue = DispatchQueue(label: "com.ethanngai.ember.subminimum", qos: .userInteractive)
    private let engineQueueKey = DispatchSpecificKey<Void>()
    private var cycleTimer: DispatchSourceTimer?
    private var nextCycleDeadline: DispatchTime?
    private var restoreBrightness: Double?
    private var generation = 0
    private(set) var isRunning = false
    private var startTimestamp: Date?
    private var cyclesSinceRecoveryCheck = 0
    private var cycleDitherIndex = 0
    /// Recovery reads are cheap but `getBrightness` still hops into a private framework, so throttle the polling.
    private let recoveryCheckInterval = 5

    /// The engine depends only on CoreBrightness writes so media-key loops cannot reappear here.
    init(controller: KeyboardBrightnessBackend) {
        self.controller = controller
        engineQueue.setSpecific(key: engineQueueKey, value: ())
    }

    /// Starting saves the user's current level once, then begins a stable timer that triggers the off fade.
    func start(profile: CoreBrightnessFadeProfile) -> Bool {
        syncOnEngineQueue {
            startOnEngineQueue(profile: profile)
        }
    }

    /// Stopping restores the pre-enable level once so user brightness is not left at Ember's low target.
    func stop() {
        syncOnEngineQueue {
            stopOnEngineQueue(restore: true)
        }
    }

    /// Isolating mutable timing state prevents menu tracking from stretching the visible anchor interval.
    private func syncOnEngineQueue<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            return body()
        }

        return engineQueue.sync(execute: body)
    }

    /// Repeated starts are profile updates; they should not flash the visible anchor while the loop is already active.
    private func startOnEngineQueue(profile: CoreBrightnessFadeProfile) -> Bool {
        do {
            let wasRunning = isRunning
            if restoreBrightness == nil {
                restoreBrightness = try controller.getBrightness()
            }

            if !wasRunning {
                try writeAnimatedAnchor(profile: profile)
            }
            isRunning = true
            if !wasRunning {
                startTimestamp = Date()
            }
            cyclesSinceRecoveryCheck = 0
            installTimer(profile: profile)
            return true
        } catch {
            cycleTimer?.cancel()
            cycleTimer = nil
            isRunning = false
            startTimestamp = nil
            return false
        }
    }

    /// Internal stop is callable from timer callbacks without re-entering the serial engine queue.
    private func stopOnEngineQueue(restore: Bool) {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil
        nextCycleDeadline = nil
        startTimestamp = nil
        cycleDitherIndex = 0

        if restore, let restoreBrightness {
            try? controller.setBrightness(restoreBrightness)
        }

        restoreBrightness = nil
        isRunning = false
    }

    /// One-shot timers avoid long phase-lock with CoreBrightness' own animation cadence.
    private func installTimer(profile: CoreBrightnessFadeProfile) {
        generation += 1
        let activeGeneration = generation

        cycleTimer?.cancel()
        nextCycleDeadline = .now() + .milliseconds(cycleInterval(for: profile))
        scheduleSubCycleEvents(profile: profile, generation: activeGeneration)
        scheduleNextCycle(profile: profile, generation: activeGeneration)
    }

    /// Scheduling against absolute deadlines prevents CoreBrightness write latency from becoming visible cadence jitter.
    private func scheduleNextCycle(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        let timer = DispatchSource.makeTimerSource(queue: engineQueue)
        let deadline = nextCycleDeadline ?? (.now() + .milliseconds(cycleInterval(for: profile)))
        timer.schedule(
            deadline: deadline,
            leeway: .milliseconds(max(profile.timerLeewayMs, 0))
        )
        timer.setEventHandler { [weak self] in
            self?.performCycle(profile: profile, generation: activeGeneration)
        }
        cycleTimer = timer
        timer.resume()
    }

    /// Each cycle anchors at the lowest normal level, then asks CoreBrightness to perform the off animation.
    private func performCycle(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }

        if profile.adaptiveRecoveryEnabled, applyRecoveryIfNeeded(profile: profile) {
            advanceCycleDeadline(profile: profile)
            scheduleNextCycle(profile: profile, generation: activeGeneration)
            return
        }

        do {
            try writeAnimatedAnchor(profile: profile)
        } catch {
            stopOnEngineQueue(restore: true)
            return
        }

        scheduleSubCycleEvents(profile: profile, generation: activeGeneration)
        advanceCycleDeadline(profile: profile)
        scheduleNextCycle(profile: profile, generation: activeGeneration)
    }

    /// Cycle spacing stays fixed to the profile so the perceived level is not modulated by queue or API latency.
    private func advanceCycleDeadline(profile: CoreBrightnessFadeProfile) {
        let interval = cycleInterval(for: profile)
        let minimumFutureDeadline = DispatchTime.now() + .milliseconds(profile.anchorHoldIntervalMs + 4)
        let proposedDeadline = (nextCycleDeadline ?? .now()) + .milliseconds(interval)

        nextCycleDeadline = proposedDeadline.uptimeNanoseconds > minimumFutureDeadline.uptimeNanoseconds
            ? proposedDeadline
            : minimumFutureDeadline
    }

    /// Sub-events stagger the off fade and any corrective re-anchors so brightness and flicker tune independently.
    private func scheduleSubCycleEvents(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        let fadeDelay = profile.anchorHoldIntervalMs
        scheduleWrite(delayMs: fadeDelay, generation: activeGeneration) { [weak self] in
            try self?.controller.setBrightness(0, fadeSpeed: profile.fadeSpeed)
        }

        let boost = currentStartupBoost(profile: profile)

        // Corrections use the same animated path because slider-like movement is what enters the hidden low range.
        for index in 0..<max(profile.correctionCount, 0) {
            let baseDelay = profile.anchorHoldMs
                + profile.fadeDelayBeforeReanchorMs
                + index * profile.correctionSpacingMs
            let correctionDelay = max(baseDelay + jitter(profile.jitterMs), fadeDelay + 1)
            let correctionLevel = profile.correctionLevel(index: index, boost: boost)

            scheduleWrite(delayMs: correctionDelay, generation: activeGeneration) { [weak self] in
                try self?.controller.setBrightness(correctionLevel, fadeSpeed: profile.fadeSpeed)
            }
        }
    }

    /// Reads brightness on a throttle and reasserts the anchor when the keyboard has drifted below a small fraction of it.
    private func applyRecoveryIfNeeded(profile: CoreBrightnessFadeProfile) -> Bool {
        cyclesSinceRecoveryCheck += 1
        guard cyclesSinceRecoveryCheck >= recoveryCheckInterval else {
            return false
        }
        cyclesSinceRecoveryCheck = 0

        guard let observed = try? controller.getBrightness() else {
            return false
        }

        let recoveryThreshold = profile.anchorBrightness * 0.25
        guard observed < recoveryThreshold else {
            return false
        }

        // Recovery still uses animation so the next off leg starts from the same path as a manual slider gesture.
        try? controller.setBrightness(min(profile.anchorWriteLevel, profile.maxPulseBrightness), fadeSpeed: profile.fadeSpeed)
        return true
    }

    /// Re-anchors through CoreBrightness animation so each cycle resembles dragging the native slider back on.
    private func writeAnimatedAnchor(profile: CoreBrightnessFadeProfile) throws {
        try controller.setBrightness(profile.anchorWriteLevel, fadeSpeed: profile.fadeSpeed)
    }

    /// During the startup window the configured boost multiplier scales correction intensity to reliably engage the LEDs.
    private func currentStartupBoost(profile: CoreBrightnessFadeProfile) -> Double {
        guard profile.startupDurationMs > 0,
              profile.startupBoostStrength > 1.0,
              let startTimestamp else {
            return 1.0
        }

        let elapsedMs = Date().timeIntervalSince(startTimestamp) * 1_000
        return elapsedMs < Double(profile.startupDurationMs) ? profile.startupBoostStrength : 1.0
    }

    /// Centralizes generation-guarded async writes so every sub-event respects start/stop cancellation.
    private func scheduleWrite(
        delayMs: Int,
        generation activeGeneration: Int,
        write: @escaping () throws -> Void
    ) {
        engineQueue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
            guard let self, self.isRunning, activeGeneration == self.generation else {
                return
            }

            do {
                try write()
            } catch {
                self.stopOnEngineQueue(restore: true)
            }
        }
    }

    /// Correction jitter remains random because manual correction profiles are already an advanced calibration path.
    private func jitter(_ amount: Int) -> Int {
        guard amount > 0 else { return 0 }
        return Int.random(in: -amount...amount)
    }

    /// A zero-sum phase pattern prevents native animation lockstep without creating a long-run brightness drift.
    private func cycleInterval(for profile: CoreBrightnessFadeProfile) -> Int {
        max(profile.timerIntervalMs + cycleDither(profile.jitterMs), profile.anchorHoldIntervalMs + 4)
    }

    /// Deterministic de-phasing avoids rare long or short random intervals that read as large brightness spikes.
    private func cycleDither(_ amount: Int) -> Int {
        guard amount > 0 else { return 0 }

        let clampedAmount = min(amount, HoldProfileRange.jitterMs.upperBound)
        let pattern = [-clampedAmount, 0, clampedAmount, 0]
        let offset = pattern[cycleDitherIndex % pattern.count]
        cycleDitherIndex += 1
        return offset
    }
}
