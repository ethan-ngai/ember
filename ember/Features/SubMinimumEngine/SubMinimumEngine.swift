import Darwin
import Foundation

/// Maintains below-minimum keyboard illumination through CoreBrightness fade animation.
///
/// Two modes, chosen by hardware capability:
///
/// **Servo (primary, needs the PWM duty probe):** `setBrightness:fadeSpeed:` treats fade speed as
/// duration. Slow fades step PWM duty through the hidden 1...68 range, one tick per
/// ~16.7 ms evaluation. The servo reads the live duty register every few milliseconds and retargets
/// the animation only when duty crosses the setpoint band.
///
/// **Strobe (fallback):** strict repeating pulses at 15-38 Hz with `mach_wait_until` holds.
final class SubMinimumEngine {
    private let backend: KeyboardBrightnessBackend
    private let dutyProbe: KeyboardDutyProbing?
    private let engineQueue = DispatchQueue(label: "com.ethanngai.ember.subminimum", qos: .userInteractive)
    private let engineQueueKey = DispatchSpecificKey<Void>()
    private var cycleTimer: DispatchSourceTimer?
    private var restoreBrightness: Double?
    private var generation = 0
    private(set) var isRunning = false
    private var lastCycleStart: DispatchTime?

    private var servoActive = false
    private var servoTargetDuty = 1
    private var servoHeadingUp = false
    private var servoLastDuty = -1
    private var servoTickCount = 0
    private var servoLastMovementTick = 0
    private var servoStallRetries = 0

    /// Native minimum; all sub-minimum duty targets lie along the fade path toward it.
    private let anchorLevel = 1.0 / 16.0
    /// 8 ms polling is below one backlightd animation evaluation (~16.7 ms).
    private let servoTickIntervalMs = 8
    /// Hold ramp moves ~0.3 duty ticks per evaluation; steady ripple is +/-1 tick.
    private let servoHoldRampMs: Int32 = 4000
    /// Far from the setpoint (start, slider drags) a faster ramp converges in a few hundred ms.
    private let servoApproachRampMs: Int32 = 500
    /// Distance threshold for the faster approach ramp.
    private let servoApproachDistance = 5

    /// Uses direct CoreBrightness writes; optional duty probe enables servo mode.
    init(backend: KeyboardBrightnessBackend, dutyProbe: KeyboardDutyProbing? = nil) {
        self.backend = backend
        self.dutyProbe = dutyProbe
        engineQueue.setSpecific(key: engineQueueKey, value: ())
    }

    /// Starts the supported mode after saving one restore level.
    func start(profile: SubMinimumProfile) -> Bool {
        syncOnEngineQueue {
            startOnEngineQueue(profile: profile)
        }
    }

    /// Restores the saved pre-enable brightness once.
    func stop() {
        syncOnEngineQueue {
            stopOnEngineQueue(restore: true)
        }
    }

    /// Serializes timing state away from SwiftUI event tracking.
    private func syncOnEngineQueue<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: engineQueueKey) != nil {
            return body()
        }

        return engineQueue.sync(execute: body)
    }

    /// Treats repeated starts as profile updates, not hardware reclaims.
    private func startOnEngineQueue(profile: SubMinimumProfile) -> Bool {
        do {
            if restoreBrightness == nil {
                restoreBrightness = try backend.getBrightness()
            }

            if isRunning {
                if servoActive {
                    servoTargetDuty = profile.servoTargetDuty
                } else {
                    retimeKeepingPhase(profile: profile)
                }
                return true
            }

            if dutyProbe != nil {
                try startServoOnEngineQueue(profile: profile)
            } else {
                try startStrobeOnEngineQueue(profile: profile)
            }
            return true
        } catch {
            cycleTimer?.cancel()
            cycleTimer = nil
            isRunning = false
            servoActive = false
            lastCycleStart = nil
            backend.endExclusiveControl()
            return false
        }
    }

    /// Starts with the fast approach ramp; the tick loop controls from the first crossing.
    private func startServoOnEngineQueue(profile: SubMinimumProfile) throws {
        backend.beginExclusiveControl()
        servoActive = true
        servoTargetDuty = profile.servoTargetDuty
        servoHeadingUp = true
        servoLastDuty = -1
        servoTickCount = 0
        servoLastMovementTick = 0
        servoStallRetries = 0
        try backend.setBrightness(anchorLevel, fadeSpeed: servoApproachRampMs)
        isRunning = true
        generation += 1
        installServoTimer(generation: generation)
    }

    /// First strobe pulse anchors synchronously; off fade is queued to avoid blocking startup.
    private func startStrobeOnEngineQueue(profile: SubMinimumProfile) throws {
        backend.beginExclusiveControl()
        let cycleStart = DispatchTime.now()
        try backend.setBrightness(anchorLevel, fadeSpeed: profile.fadeSpeed)
        isRunning = true
        lastCycleStart = cycleStart
        generation += 1
        scheduleFirstOffFade(profile: profile, generation: generation, cycleStart: cycleStart)
        installTimer(profile: profile, firstDeadline: cycleStart + .milliseconds(profile.timerIntervalMs))
    }

    /// Timer-safe stop path; caller is already on the engine queue.
    private func stopOnEngineQueue(restore: Bool) {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil
        lastCycleStart = nil
        servoActive = false
        servoHeadingUp = false

        if restore, let restoreBrightness {
            try? backend.setBrightness(restoreBrightness)
        }

        restoreBrightness = nil
        if isRunning {
            backend.endExclusiveControl()
        }
        isRunning = false
    }

    /// Small leeway permits batching while preserving sub-evaluation reaction time.
    private func installServoTimer(generation activeGeneration: Int) {
        cycleTimer?.cancel()

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: engineQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(servoTickIntervalMs),
            repeating: .milliseconds(servoTickIntervalMs),
            leeway: .milliseconds(2)
        )
        timer.setEventHandler { [weak self] in
            self?.performServoTick(generation: activeGeneration)
        }
        cycleTimer = timer
        timer.resume()
    }

    /// Retargets only on band crossings; stalled hardware retries with backoff.
    private func performServoTick(generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }
        guard let reading = dutyProbe?.dutyReading() else {
            return
        }

        let duty = reading.isEnabled ? reading.duty : 0
        servoTickCount += 1
        if duty != servoLastDuty {
            servoLastDuty = duty
            servoLastMovementTick = servoTickCount
            servoStallRetries = 0
        }

        let target = servoTargetDuty
        let bandLow = max(target - 1, 1)
        // Backoff limits write spam during idle-dim suppression.
        let stallThreshold = min(6 + servoStallRetries * 25, 125)
        let stalled = servoTickCount - servoLastMovementTick > stallThreshold

        let ramp: Int32 = abs(duty - target) >= servoApproachDistance ? servoApproachRampMs : servoHoldRampMs

        do {
            if duty > target, servoHeadingUp || stalled {
                servoHeadingUp = false
                servoLastMovementTick = servoTickCount
                if stalled { servoStallRetries += 1 }
                try backend.setBrightness(0, fadeSpeed: ramp)
            } else if duty <= bandLow, !servoHeadingUp || (stalled && duty < bandLow) {
                servoHeadingUp = true
                servoLastMovementTick = servoTickCount
                if stalled { servoStallRetries += 1 }
                try backend.setBrightness(anchorLevel, fadeSpeed: ramp)
            }
        } catch {
            stopOnEngineQueue(restore: true)
        }
    }

    /// Absolute pulse grid; late wakes do not shift the schedule.
    private func installTimer(profile: SubMinimumProfile, firstDeadline: DispatchTime) {
        cycleTimer?.cancel()

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: engineQueue)
        timer.schedule(
            deadline: firstDeadline,
            repeating: .milliseconds(profile.timerIntervalMs)
        )
        let activeGeneration = generation
        timer.setEventHandler { [weak self] in
            self?.performCycle(profile: profile, generation: activeGeneration)
        }
        cycleTimer = timer
        timer.resume()
    }

    /// Retimes from the previous pulse without canceling pending writes.
    private func retimeKeepingPhase(profile: SubMinimumProfile) {
        let anchor = lastCycleStart ?? DispatchTime.now()
        let proposed = anchor + .milliseconds(profile.timerIntervalMs)
        let earliest = DispatchTime.now() + .milliseconds(1)
        installTimer(profile: profile, firstDeadline: max(proposed, earliest))
    }

    /// Synchronous pulse path; bright-window jitter is sub-millisecond.
    private func performCycle(profile: SubMinimumProfile, generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }

        lastCycleStart = DispatchTime.now()

        do {
            try backend.setBrightness(anchorLevel, fadeSpeed: profile.fadeSpeed)
            // Measure from write return; write latency cannot shorten the bright window.
            preciseWait(milliseconds: profile.anchorHoldIntervalMs)
            try backend.setBrightness(0, fadeSpeed: profile.fadeSpeed)
        } catch {
            stopOnEngineQueue(restore: true)
        }
    }

    /// First-cycle off fade, guarded against start/stop cancellation.
    private func scheduleFirstOffFade(
        profile: SubMinimumProfile,
        generation activeGeneration: Int,
        cycleStart: DispatchTime
    ) {
        engineQueue.asyncAfter(deadline: cycleStart + .milliseconds(profile.anchorHoldIntervalMs)) { [weak self] in
            guard let self, self.isRunning, activeGeneration == self.generation else {
                return
            }

            do {
                try self.backend.setBrightness(0, fadeSpeed: profile.fadeSpeed)
            } catch {
                self.stopOnEngineQueue(restore: true)
            }
        }
    }

    /// Constant for the process lifetime.
    private static let machTimebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// `mach_wait_until` avoids dispatch's load-dependent millisecond slop.
    private func preciseWait(milliseconds: Int) {
        guard milliseconds > 0 else {
            return
        }

        let nanoseconds = UInt64(milliseconds) * 1_000_000
        let ticks = nanoseconds * UInt64(Self.machTimebase.denom) / UInt64(Self.machTimebase.numer)
        mach_wait_until(mach_absolute_time() + ticks)
    }
}
