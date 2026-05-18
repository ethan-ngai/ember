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
        #expect(profile.fadeSpeed == 4)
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
        #expect(SubMinimumLevel.allCases.allSatisfy { $0.coreBrightnessFadeProfile.jitterMs == 1 })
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

/// Recording writes exposes cadence regressions without touching real keyboard brightness in tests.
private final class RecordingBrightnessBackend: KeyboardBrightnessBackend {
    private let lock = NSLock()
    private var recordedWrites: [(value: Double, fadeSpeed: Int32)] = []
    private var brightness: Double
    var writes: [(value: Double, fadeSpeed: Int32)] {
        lock.withLock {
            recordedWrites
        }
    }

    /// Tests need a stable restore point so stop behavior can be asserted.
    init(initialBrightness: Double) {
        brightness = initialBrightness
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

    /// Recording the fade speed proves the engine is using the animated CoreBrightness off path.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        lock.withLock {
            brightness = value
            recordedWrites.append((value, fadeSpeed))
        }
    }
}
