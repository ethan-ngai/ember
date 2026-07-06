import Darwin
import Foundation

/// Maintains below-minimum keyboard illumination by repeatedly entering CoreBrightness' off animation.
///
/// The pulse train runs at 15–38 Hz, well inside flicker perception, so the engine's whole job is
/// cycle-to-cycle consistency: one strict repeating timer on an absolute grid, and a synchronous
/// anchor → hold → off pulse whose bright window is timed with `mach_wait_until` rather than
/// dispatch scheduling. Pulses are never dropped — a missing pulse at this frequency reads as a
/// dark flash, which is worse than any late wake it could compensate for.
final class SubMinimumEngine {
    private let controller: KeyboardBrightnessBackend
    private let dutyProbe: KeyboardDutyProbing?
    private let engineQueue = DispatchQueue(label: "com.ethanngai.ember.subminimum", qos: .userInteractive)
    private let engineQueueKey = DispatchSpecificKey<Void>()
    private var cycleTimer: DispatchSourceTimer?
    private var restoreBrightness: Double?
    private var generation = 0
    private(set) var isRunning = false
    private var startTimestamp: Date?
    private var lastCycleStart: DispatchTime?
    private var cycleDitherIndex = 0
    /// Hardware duty above the intended 1-tick pulse means a backlightd animation step escaped.
    private let escapedDutyThreshold = 2
    /// Watchdog checkpoints (ms after the anchor): measured escapes land anywhere from +1.5 ms
    /// (a brighter first ramp step) to +30 ms (a stalled off command losing to the animation timer).
    private let watchdogCheckpointsMs = [4, 9, 15, 22, 30, 38]

    /// The engine depends only on CoreBrightness writes so media-key loops cannot reappear here.
    /// The optional duty probe enables the flash watchdog; without it the strobe still runs.
    init(controller: KeyboardBrightnessBackend, dutyProbe: KeyboardDutyProbing? = nil) {
        self.controller = controller
        self.dutyProbe = dutyProbe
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

    /// Repeated starts are profile updates; they retime the existing pulse grid without writing anything,
    /// so slider drags and power-state notifications cannot flash or phase-shift the visible cadence.
    private func startOnEngineQueue(profile: CoreBrightnessFadeProfile) -> Bool {
        do {
            if restoreBrightness == nil {
                restoreBrightness = try controller.getBrightness()
            }

            if isRunning {
                retimeKeepingPhase(profile: profile)
                return true
            }

            controller.beginExclusiveControl()
            let cycleStart = DispatchTime.now()
            try writeAnimatedAnchor(profile: profile)
            isRunning = true
            startTimestamp = Date()
            lastCycleStart = cycleStart
            generation += 1
            // The first cycle's tail is scheduled asynchronously so enabling never blocks the caller;
            // every subsequent pulse runs synchronously inside the timer handler for tight timing.
            scheduleCycleTail(profile: profile, generation: generation, cycleStart: cycleStart)
            installTimer(profile: profile, firstDeadline: cycleStart + .milliseconds(profile.timerIntervalMs))
            return true
        } catch {
            cycleTimer?.cancel()
            cycleTimer = nil
            isRunning = false
            startTimestamp = nil
            lastCycleStart = nil
            controller.endExclusiveControl()
            return false
        }
    }

    /// Internal stop is callable from timer callbacks without re-entering the serial engine queue.
    private func stopOnEngineQueue(restore: Bool) {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil
        startTimestamp = nil
        lastCycleStart = nil
        cycleDitherIndex = 0

        if restore, let restoreBrightness {
            try? controller.setBrightness(restoreBrightness)
        }

        restoreBrightness = nil
        if isRunning {
            controller.endExclusiveControl()
        }
        isRunning = false
    }

    /// A single strict repeating timer keeps every pulse on an absolute grid: late wakes shift one pulse,
    /// not the schedule, and `.strict` opts the background app out of App Nap timer coalescing.
    private func installTimer(profile: CoreBrightnessFadeProfile, firstDeadline: DispatchTime) {
        cycleTimer?.cancel()

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: engineQueue)
        timer.schedule(
            deadline: firstDeadline,
            repeating: .milliseconds(profile.timerIntervalMs),
            leeway: .milliseconds(max(profile.timerLeewayMs, 0))
        )
        let activeGeneration = generation
        timer.setEventHandler { [weak self] in
            self?.performCycle(profile: profile, generation: activeGeneration)
        }
        cycleTimer = timer
        timer.resume()
    }

    /// Profile changes while running swap the timer but anchor its first deadline to the previous pulse,
    /// so the user sees the new cadence without a stretched or compressed dark gap at the transition.
    /// The generation is left untouched so the current cycle's pending writes still land.
    private func retimeKeepingPhase(profile: CoreBrightnessFadeProfile) {
        let anchor = lastCycleStart ?? DispatchTime.now()
        let proposed = anchor + .milliseconds(profile.timerIntervalMs)
        let earliest = DispatchTime.now() + .milliseconds(1)
        installTimer(profile: profile, firstDeadline: max(proposed, earliest))
    }

    /// One pulse: optional dither, anchor write, precise hold, off fade. Running it synchronously keeps
    /// the bright window — the quantity the eye integrates — stable to well under a millisecond.
    private func performCycle(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }

        preciseWait(milliseconds: cycleDither(profile.jitterMs))
        let cycleStart = DispatchTime.now()
        lastCycleStart = cycleStart

        do {
            try writeAnimatedAnchor(profile: profile)
            // The hold is measured from when the anchor write returns, so write latency cannot
            // shorten the bright window and modulate perceived brightness.
            preciseWait(milliseconds: profile.anchorHoldIntervalMs)
            try controller.setBrightness(0, fadeSpeed: profile.fadeSpeed)
        } catch {
            stopOnEngineQueue(restore: true)
            return
        }

        scheduleCorrections(profile: profile, generation: activeGeneration, cycleStart: cycleStart)
        scheduleWatchdog(profile: profile, generation: activeGeneration, cycleStart: cycleStart)
    }

    /// Cuts escaped backlightd animation frames before they render as visible flashes.
    ///
    /// Roughly one strobe cycle in 600, backlightd's animation timer beats the queued off command
    /// and drives a full-brightness PWM frame; no write timing on our side can prevent that race.
    /// Polling the duty register at a few points across the cycle catches the escape within a few
    /// milliseconds and gates it with an instant write, truncating a ~20 ms flash below visibility.
    private func scheduleWatchdog(
        profile: CoreBrightnessFadeProfile,
        generation activeGeneration: Int,
        cycleStart: DispatchTime
    ) {
        // Correction profiles legitimately hold duty above one tick, so the watchdog must stand down.
        guard let dutyProbe, profile.correctionCount == 0 else {
            return
        }

        for checkpointMs in watchdogCheckpointsMs where checkpointMs < profile.timerIntervalMs {
            scheduleWrite(deadline: cycleStart + .milliseconds(checkpointMs), generation: activeGeneration) { [weak self] in
                guard let self,
                      let reading = dutyProbe.dutyReading(),
                      reading.isEnabled,
                      reading.duty >= self.escapedDutyThreshold else {
                    return
                }

                try self.controller.setBrightness(0)
            }
        }
    }

    /// The first cycle after enabling schedules its off fade and corrections from the anchor timestamp.
    private func scheduleCycleTail(
        profile: CoreBrightnessFadeProfile,
        generation activeGeneration: Int,
        cycleStart: DispatchTime
    ) {
        scheduleWrite(
            deadline: cycleStart + .milliseconds(profile.anchorHoldIntervalMs),
            generation: activeGeneration
        ) { [weak self] in
            try self?.controller.setBrightness(0, fadeSpeed: profile.fadeSpeed)
        }

        scheduleCorrections(profile: profile, generation: activeGeneration, cycleStart: cycleStart)
        scheduleWatchdog(profile: profile, generation: activeGeneration, cycleStart: cycleStart)
    }

    /// Corrections use the same animated path because slider-like movement is what enters the hidden low range.
    private func scheduleCorrections(
        profile: CoreBrightnessFadeProfile,
        generation activeGeneration: Int,
        cycleStart: DispatchTime
    ) {
        guard profile.correctionCount > 0 else {
            return
        }

        let fadeDelay = profile.anchorHoldIntervalMs
        let boost = currentStartupBoost(profile: profile)

        for index in 0..<profile.correctionCount {
            let baseDelay = profile.anchorHoldMs
                + profile.fadeDelayBeforeReanchorMs
                + index * profile.correctionSpacingMs
            let correctionDelay = max(baseDelay + jitter(profile.jitterMs), fadeDelay + 1)
            let correctionLevel = profile.correctionLevel(index: index, boost: boost)

            scheduleWrite(deadline: cycleStart + .milliseconds(correctionDelay), generation: activeGeneration) { [weak self] in
                try self?.controller.setBrightness(correctionLevel, fadeSpeed: profile.fadeSpeed)
            }
        }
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
        deadline: DispatchTime,
        generation activeGeneration: Int,
        write: @escaping () throws -> Void
    ) {
        engineQueue.asyncAfter(deadline: deadline) { [weak self] in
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

    /// Alternating a small phase offset inside the cycle de-phases CoreBrightness' own animation cadence
    /// without perturbing the timer grid, so long-run average brightness is unaffected.
    private func cycleDither(_ amount: Int) -> Int {
        guard amount > 0 else { return 0 }

        let clampedAmount = min(amount, HoldProfileRange.jitterMs.upperBound)
        let offset = cycleDitherIndex.isMultiple(of: 2) ? 0 : clampedAmount
        cycleDitherIndex += 1
        return offset
    }

    /// Mach timebase conversion is cached because it is constant for the life of the process.
    private static let machTimebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// `mach_wait_until` holds the bright window to sub-millisecond precision; dispatch `asyncAfter`
    /// carries millisecond-scale, load-dependent slop that the eye reads as brightness flicker.
    private func preciseWait(milliseconds: Int) {
        guard milliseconds > 0 else {
            return
        }

        let nanoseconds = UInt64(milliseconds) * 1_000_000
        let ticks = nanoseconds * UInt64(Self.machTimebase.denom) / UInt64(Self.machTimebase.numer)
        mach_wait_until(mach_absolute_time() + ticks)
    }
}
