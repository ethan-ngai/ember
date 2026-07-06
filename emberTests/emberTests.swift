import Foundation
import Testing
@testable import ember

struct emberTests {

    @Test @MainActor func subMinimumEngineUsesCoalescedCoreBrightnessFadeCycles() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(controller: backend)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(profile.timerIntervalMs == 47)
        #expect(profile.timerLeewayMs == 0)
        #expect(profile.anchorHoldIntervalMs == 2)
        #expect(profile.fadeSpeed == 8)
        #expect(engine.start(profile: profile))
        #expect(backend.writes.count == 1)
        #expect(backend.writes.first?.value == profile.anchorBrightness)
        #expect(backend.writes.first?.fadeSpeed == profile.fadeSpeed)

        try await Task.sleep(for: .milliseconds(20))
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed == profile.fadeSpeed })

        engine.stop()
        #expect(backend.writes.last?.value == 0.5)
    }

    @Test @MainActor func runningProfileUpdatesDoNotReflashAnchorImmediately() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(controller: backend)

        let originalProfile = SubMinimumLevel.low.coreBrightnessFadeProfile
        let updatedProfile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(engine.start(profile: originalProfile))
        try await Task.sleep(for: .milliseconds(10))
        let writesBeforeUpdate = backend.writes

        #expect(engine.start(profile: updatedProfile))
        let writesAfterUpdate = backend.writes

        #expect(writesAfterUpdate.count == writesBeforeUpdate.count)
        #expect(writesAfterUpdate.last?.value != updatedProfile.anchorBrightness)

        engine.stop()
    }

    @Test @MainActor func slowAnchorWritesNeitherBurstNorDropPulses() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5, nonzeroWriteDelayMs: 20)
        let engine = SubMinimumEngine(controller: backend)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(125))
        engine.stop()

        // Slow writes shift individual pulses but the absolute timer grid bounds how many can occur,
        // and every anchor must be followed by an off fade before the next anchor — no bright bursts.
        let pulseWrites = backend.writes.filter { $0.value == profile.anchorBrightness || $0.value == 0 }
        let anchorCount = pulseWrites.filter { $0.value == profile.anchorBrightness }.count
        #expect(anchorCount >= 1)
        #expect(anchorCount <= 4)

        var previousWasAnchor = false
        for write in pulseWrites {
            if write.value == profile.anchorBrightness {
                #expect(!previousWasAnchor)
                previousWasAnchor = true
            } else {
                previousWasAnchor = false
            }
        }
    }

    @Test @MainActor func steadyStatePulseCadenceStaysOnTheTimerGrid() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(controller: backend)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(500))
        engine.stop()

        let anchorTimes = backend.writes.filter { $0.value == profile.anchorBrightness }.map(\.timestamp)
        let intervals = zip(anchorTimes, anchorTimes.dropFirst()).map { ($1 - $0) * 1_000 }
        #expect(intervals.count >= 8)
        // Dropped pulses read as dark flashes; doubled-up pulses read as bright flashes. Either shows
        // up here as an interval far from the 47 ms grid even under test-host scheduling noise.
        #expect(intervals.allSatisfy { $0 > Double(profile.timerIntervalMs) * 0.7 })
        #expect(intervals.allSatisfy { $0 < Double(profile.timerIntervalMs) * 1.5 })

        // The bright window (anchor to off fade) is what the eye integrates; it must stay near the
        // configured hold rather than wandering with dispatch scheduling slop.
        let pulseWrites = backend.writes.filter { $0.value == profile.anchorBrightness || $0.value == 0 }
        var brightWindowsMs: [Double] = []
        for (current, next) in zip(pulseWrites, pulseWrites.dropFirst()) where current.value == profile.anchorBrightness && next.value == 0 {
            brightWindowsMs.append((next.timestamp - current.timestamp) * 1_000)
        }
        // The first cycle's off fade is dispatch-scheduled by design; steady-state windows are precise.
        let steadyStateWindows = brightWindowsMs.dropFirst()
        #expect(steadyStateWindows.count >= 7)
        #expect(steadyStateWindows.allSatisfy { $0 >= Double(profile.anchorHoldIntervalMs) })
        #expect(steadyStateWindows.allSatisfy { $0 < Double(profile.anchorHoldIntervalMs) + 4 })
    }

    @Test @MainActor func watchdogCutsEscapedAnimationFrames() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        // Simulate backlightd losing the race: hardware reports an escaped full-brightness frame.
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: 69, isEnabled: true))
        let engine = SubMinimumEngine(controller: backend, dutyProbe: probe)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(30))
        engine.stop()

        // The cut is an instant (fadeSpeed 0) off write, distinct from the animated off fade.
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed == 0 })
    }

    @Test @MainActor func watchdogStaysQuietForIntendedPulses() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: 1, isEnabled: true))
        let engine = SubMinimumEngine(controller: backend, dutyProbe: probe)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(30))
        engine.stop()

        let instantOffs = backend.writes.filter { $0.value == 0 && $0.fadeSpeed == 0 }
        #expect(instantOffs.isEmpty)
    }

    @Test func shippedProfilesKeepDimBaselineWithoutCorrectionPulses() {
        func stored(interruptDelay: Int, correction: Int) -> HoldProfile {
            HoldProfile(
                interruptDelayMs: interruptDelay,
                correctionIntervalMs: correction,
                anchorBrightness: 1.0 / 16.0,
                fadeSpeed: 3,
                timerLeewayMs: 1,
                fadeDelayBeforeReanchorMs: 28,
                reanchorStrength: 1.0,
                correctionCount: 0,
                correctionSpacingMs: 12,
                jitterMs: 0,
                dimmingCurve: .linear,
                startupBoostStrength: 1.0,
                startupDurationMs: 0,
                microPulseShape: .flat,
                targetAverageBrightness: 0,
                maxPulseBrightness: 1.0,
                adaptiveRecoveryEnabled: false
            )
        }

        let staleProfile = CalibrationProfile(
            minimum: SubMinimumLevel.minimum.defaultProfile,
            ultraLow: SubMinimumLevel.ultraLow.defaultProfile,
            veryLow: stored(interruptDelay: 1, correction: 16),
            low: stored(interruptDelay: 2, correction: 14),
            mediumLow: stored(interruptDelay: 3, correction: 12),
            nearMinimum: SubMinimumLevel.nearMinimum.defaultProfile,
            level7: SubMinimumLevel.level7.defaultProfile,
            level8: SubMinimumLevel.level8.defaultProfile,
            level9: SubMinimumLevel.level9.defaultProfile,
            level10: SubMinimumLevel.level10.defaultProfile,
            calibratedAt: Date()
        )

        #expect(staleProfile.fadeProfile(for: .minimum).timerIntervalMs == 66)
        #expect(staleProfile.fadeProfile(for: .ultraLow).timerIntervalMs == 61)
        #expect(staleProfile.fadeProfile(for: .veryLow).timerIntervalMs == 57)
        #expect(staleProfile.fadeProfile(for: .low).timerIntervalMs == 52)
        #expect(staleProfile.fadeProfile(for: .mediumLow).timerIntervalMs == 47)
        #expect(staleProfile.fadeProfile(for: .nearMinimum).timerIntervalMs == 43)
        #expect(staleProfile.fadeProfile(for: .level10).timerIntervalMs == 26)
        #expect(SubMinimumLevel.allCases.allSatisfy { $0.coreBrightnessFadeProfile.correctionCount == 0 })
        #expect(SubMinimumLevel.allCases.allSatisfy { $0.coreBrightnessFadeProfile.maxPulseBrightness == 1.0 })
        // Measured on hardware: backlightd's up-ramp starts at PWM duty 1/960 only at fade speeds >= 6;
        // slower speeds start at duty 2-69, which renders as intermittent visible flashes.
        #expect(SubMinimumLevel.allCases.allSatisfy { $0.coreBrightnessFadeProfile.fadeSpeed >= 6 })
    }

    @Test func shippedPresetsUseSmoothedTopEndCycleSteps() {
        let intervals = SubMinimumLevel.allCases.map { $0.coreBrightnessFadeProfile.timerIntervalMs }
        let deltas = zip(intervals, intervals.dropFirst()).map { $0 - $1 }
        let holdRatios = SubMinimumLevel.allCases.map {
            Double($0.coreBrightnessFadeProfile.anchorHoldIntervalMs) / Double($0.coreBrightnessFadeProfile.timerIntervalMs)
        }
        let topEndRatioDeltas = zip(holdRatios.dropFirst(6), holdRatios.dropFirst(7)).map { $1 - $0 }

        #expect(intervals == [66, 61, 57, 52, 47, 43, 38, 34, 30, 26])
        #expect(intervals.first == 66)
        #expect(intervals.last == 26)
        #expect(deltas.allSatisfy { $0 == 4 || $0 == 5 })
        #expect(SubMinimumLevel.level8.coreBrightnessFadeProfile.anchorHoldIntervalMs == 4)
        #expect(SubMinimumLevel.level9.coreBrightnessFadeProfile.anchorHoldIntervalMs == 5)
        #expect(SubMinimumLevel.level10.coreBrightnessFadeProfile.anchorHoldIntervalMs == 6)
        #expect(topEndRatioDeltas.allSatisfy { $0 > 0 && $0 < 0.07 })
        #expect(SubMinimumLevel.allCases.allSatisfy { $0.coreBrightnessFadeProfile.jitterMs == 0 })
    }

    @Test func continuousSliderInterpolatesBetweenDarkestAndNativeMinimumAdjacentTop() {
        let darkest = CalibrationProfile.legacyDefault.fadeProfile(forPosition: 0)
        let middle = CalibrationProfile.legacyDefault.fadeProfile(forPosition: 0.5)
        let brightest = CalibrationProfile.legacyDefault.fadeProfile(forPosition: 1)

        #expect(darkest.timerIntervalMs == 66)
        #expect(darkest.anchorHoldIntervalMs == 2)
        #expect(middle.timerIntervalMs < darkest.timerIntervalMs)
        #expect(middle.timerIntervalMs > brightest.timerIntervalMs)
        #expect(brightest.timerIntervalMs == 26)
        #expect(brightest.anchorHoldIntervalMs == 6)
    }

    @Test func fadeProfileExpandsTimerToFitMidCycleCorrections() {
        var calibration = CalibrationProfile.legacyDefault

        calibration.updateProfile(for: .mediumLow) { profile in
            profile.correctionCount = 3
            profile.fadeDelayBeforeReanchorMs = 30
            profile.correctionSpacingMs = 10
        }

        let fade = calibration.fadeProfile(for: .mediumLow)
        // anchorHold(2) + fadeDelay(30) + (3-1)*10 + 4 = 56; cycleInterval default = 47, so timer must widen.
        #expect(fade.timerIntervalMs == 56)
    }

    @Test func correctionLevelHonorsTargetAverageShapeAndPulseCap() {
        var calibration = CalibrationProfile.legacyDefault
        calibration.updateProfile(for: .low) { profile in
            profile.correctionCount = 3
            profile.targetAverageBrightness = 0.08
            profile.microPulseShape = .triangle
            profile.maxPulseBrightness = 0.05
            profile.startupBoostStrength = 2.0
        }

        let fade = calibration.fadeProfile(for: .low)
        // Triangle peaks in the middle; the cap clamps the loudest pulse even with full startup boost.
        #expect(fade.correctionLevel(index: 0, boost: 1.0) == 0.0)
        #expect(fade.correctionLevel(index: 1, boost: 1.0) == 0.05)
        #expect(fade.correctionLevel(index: 1, boost: 2.0) == 0.05)
    }

    @Test func calibrationProfileKnobUpdatesPersistInFadeProfile() {
        var calibration = CalibrationProfile.legacyDefault

        calibration.updateProfile(for: .low) { profile in
            profile.anchorBrightness = 0.05
            profile.interruptDelayMs = 6
            profile.correctionIntervalMs = 90
            profile.fadeSpeed = 5
            profile.timerLeewayMs = 2
            profile.fadeDelayBeforeReanchorMs = 40
            profile.reanchorStrength = 0.5
            profile.correctionCount = 2
            profile.correctionSpacingMs = 15
            profile.jitterMs = 4
        }

        let fade = calibration.fadeProfile(for: .low)
        #expect(fade.anchorBrightness == 0.05)
        #expect(fade.anchorHoldMs == 6)
        #expect(fade.cycleIntervalMs == 90)
        #expect(fade.fadeSpeed == 5)
        #expect(fade.timerLeewayMs == 2)
        #expect(fade.fadeDelayBeforeReanchorMs == 40)
        #expect(fade.reanchorStrength == 0.5)
        #expect(fade.correctionCount == 2)
        #expect(fade.correctionSpacingMs == 15)
        #expect(fade.jitterMs == 4)
        // No corrections set, so verify the level pipeline through correctionLevel directly.
        #expect(fade.correctionLevel(index: 0, boost: 1.0) == 0.025)
    }
}

/// Stubbed hardware duty state lets watchdog behavior be tested without IOKit.
private final class StubDutyProbe: KeyboardDutyProbing {
    private let reading: KeyboardDutyReading

    init(reading: KeyboardDutyReading) {
        self.reading = reading
    }

    func dutyReading() -> KeyboardDutyReading? {
        reading
    }
}

/// Recording writes exposes cadence regressions without touching real keyboard brightness in tests.
private final class RecordingBrightnessBackend: KeyboardBrightnessBackend {
    private let lock = NSLock()
    private var recordedWrites: [(value: Double, fadeSpeed: Int32, timestamp: TimeInterval)] = []
    private var brightness: Double
    private let nonzeroWriteDelayMs: Int
    var writes: [(value: Double, fadeSpeed: Int32, timestamp: TimeInterval)] {
        lock.withLock {
            recordedWrites
        }
    }

    /// Tests need a stable restore point so stop behavior can be asserted.
    init(initialBrightness: Double, nonzeroWriteDelayMs: Int = 0) {
        brightness = initialBrightness
        self.nonzeroWriteDelayMs = nonzeroWriteDelayMs
    }

    /// Reads return the last known value because the engine only needs the pre-enable restore level.
    func getBrightness() throws -> Double {
        lock.withLock {
            brightness
        }
    }

    /// Immediate writes are represented with fade speed zero, matching CoreBrightnessBackend.
    func setBrightness(_ value: Double) throws {
        try setBrightness(value, fadeSpeed: 0)
    }

    /// Recording the fade speed and a monotonic timestamp proves the engine is using the animated
    /// CoreBrightness off path and lets tests assert cadence stability directly.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        lock.withLock {
            if value > 0, nonzeroWriteDelayMs > 0 {
                Thread.sleep(forTimeInterval: Double(nonzeroWriteDelayMs) / 1_000)
            }
            brightness = value
            recordedWrites.append((value, fadeSpeed, ProcessInfo.processInfo.systemUptime))
        }
    }
}
