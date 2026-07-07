import Darwin
import Foundation

/// Maintains below-minimum keyboard illumination through CoreBrightness fade animation.
///
/// Two modes, chosen by the profile and hardware capability:
///
/// **Servo (steady levels, needs the PWM duty probe):** `setBrightness:fadeSpeed:` treats fade
/// speed as duration. Slow fades step PWM duty through the hidden 1...68 range, one tick per
/// ~16.7 ms evaluation. The servo reads the live duty register every few milliseconds and retargets
/// the animation only when duty crosses the setpoint band.
///
/// **Strobe (gated levels below steady duty 1, and full fallback without the probe):** strict
/// repeating pulses at 15-38 Hz with `mach_wait_until` holds.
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

    /// Set when the current pulse already triggered a phase hop, so two escape checks cannot
    /// double-nudge one cycle.
    private var strobeEscapeHandled = false
    /// Absolute time the next pulse's anchor write should land; the dispatch timer fires early and
    /// `mach_wait_until` closes the gap, keeping the write phase sub-millisecond stable.
    private var strobeGridTarget: DispatchTime?
    /// Dispatch timer lead absorbing its wake jitter; the precise wait consumes the remainder.
    private let strobeTimerLeadMs = 4
    /// Phase hop applied when a pulse renders above duty 1: shifts the write phase out of the
    /// render clock's latch window, where blind writes produce double-bright frames.
    private let strobeEscapeNudgeMicroseconds = 4_000
    /// Probe-read offsets after the anchor write; together they cover the full window in which an
    /// escaped (duty >= 2) frame is visible in the duty register.
    private let strobeEscapeCheckOffsetsMs = [10, 20]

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

            let useServo = dutyProbe != nil && profile.servoTargetDuty != nil

            if isRunning {
                if servoActive, useServo {
                    servoTargetDuty = profile.servoTargetDuty ?? servoTargetDuty
                } else if !servoActive, !useServo {
                    retimeKeepingPhase(profile: profile)
                } else {
                    // Crossing the steady/gated boundary swaps control laws in place; the claim
                    // and restore level are untouched.
                    try activate(profile: profile, servo: useServo)
                }
                return true
            }

            backend.beginExclusiveControl()
            try activate(profile: profile, servo: useServo)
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

    /// Starts or swaps the control law; the caller owns the claim and restore level.
    /// Servo starts with the fast approach ramp; strobe anchors its first pulse synchronously and
    /// queues the off fade so enabling never blocks the caller.
    private func activate(profile: SubMinimumProfile, servo: Bool) throws {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil
        lastCycleStart = nil
        strobeGridTarget = nil
        servoActive = servo

        if servo {
            servoTargetDuty = profile.servoTargetDuty ?? 1
            servoHeadingUp = true
            servoLastDuty = -1
            servoTickCount = 0
            servoLastMovementTick = 0
            servoStallRetries = 0
            try backend.setBrightness(anchorLevel, fadeSpeed: servoApproachRampMs)
            isRunning = true
            installServoTimer(generation: generation)
        } else {
            let cycleStart = DispatchTime.now()
            try backend.setBrightness(anchorLevel, fadeSpeed: profile.fadeSpeed)
            isRunning = true
            lastCycleStart = cycleStart
            strobeEscapeHandled = false
            scheduleFirstOffFade(profile: profile, generation: generation, cycleStart: cycleStart)
            scheduleEscapeChecks(profile: profile, generation: generation, cycleStart: cycleStart)
            installTimer(profile: profile, firstPulseAt: cycleStart + .microseconds(profile.pulsePeriodMicroseconds))
        }
    }

    /// Timer-safe stop path; caller is already on the engine queue.
    private func stopOnEngineQueue(restore: Bool) {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil
        lastCycleStart = nil
        strobeGridTarget = nil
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

    /// Absolute pulse grid; late wakes do not shift the schedule. The dispatch timer fires ahead of
    /// each grid point and the pulse path precision-waits onto it.
    private func installTimer(profile: SubMinimumProfile, firstPulseAt: DispatchTime) {
        cycleTimer?.cancel()
        strobeGridTarget = firstPulseAt

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: engineQueue)
        timer.schedule(
            deadline: firstPulseAt - .milliseconds(strobeTimerLeadMs),
            repeating: .microseconds(profile.pulsePeriodMicroseconds)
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
        let proposed = anchor + .microseconds(profile.pulsePeriodMicroseconds)
        let earliest = DispatchTime.now() + .milliseconds(1)
        installTimer(profile: profile, firstPulseAt: max(proposed, earliest))
    }

    /// Synchronous pulse path; anchor phase and bright-window jitter are both sub-millisecond.
    private func performCycle(profile: SubMinimumProfile, generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }

        let gridTarget = strobeGridTarget ?? DispatchTime.now()
        preciseWait(until: gridTarget)
        strobeGridTarget = gridTarget + .microseconds(profile.pulsePeriodMicroseconds)

        let cycleStart = DispatchTime.now()
        lastCycleStart = cycleStart
        strobeEscapeHandled = false

        do {
            try backend.setBrightness(anchorLevel, fadeSpeed: profile.fadeSpeed)
            // Measure from write return; write latency cannot shorten the bright window.
            preciseWait(milliseconds: profile.anchorHoldIntervalMs)
            try backend.setBrightness(0, fadeSpeed: profile.fadeSpeed)
        } catch {
            stopOnEngineQueue(restore: true)
            return
        }

        scheduleEscapeChecks(profile: profile, generation: activeGeneration, cycleStart: cycleStart)
    }

    /// Blind pulses occasionally render duty 2 (double brightness) when the anchor write lands in
    /// the render clock's latch window; the frame cannot be truncated, but the probe can see it and
    /// hop the pulse grid's phase out of the window so it does not recur.
    private func scheduleEscapeChecks(
        profile: SubMinimumProfile,
        generation activeGeneration: Int,
        cycleStart: DispatchTime
    ) {
        guard dutyProbe != nil else {
            return
        }

        for offsetMs in strobeEscapeCheckOffsetsMs {
            engineQueue.asyncAfter(deadline: cycleStart + .milliseconds(offsetMs)) { [weak self] in
                guard let self, self.isRunning, !self.servoActive,
                      activeGeneration == self.generation, !self.strobeEscapeHandled else {
                    return
                }
                guard let reading = self.dutyProbe?.dutyReading(),
                      reading.isEnabled, reading.duty >= 2 else {
                    return
                }

                self.strobeEscapeHandled = true
                let anchor = self.lastCycleStart ?? DispatchTime.now()
                let nudged = anchor + .microseconds(profile.pulsePeriodMicroseconds + self.strobeEscapeNudgeMicroseconds)
                self.installTimer(profile: profile, firstPulseAt: max(nudged, DispatchTime.now() + .milliseconds(1)))
            }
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

    /// Absolute-deadline variant; a no-op when the deadline already passed (late timer wake).
    private func preciseWait(until deadline: DispatchTime) {
        guard deadline > DispatchTime.now() else {
            return
        }

        let ticks = deadline.uptimeNanoseconds * UInt64(Self.machTimebase.denom) / UInt64(Self.machTimebase.numer)
        mach_wait_until(ticks)
    }
}
