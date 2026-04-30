import Foundation
import Testing
@testable import ember

struct emberTests {

    @Test @MainActor func subMinimumEngineUsesCoalescedCoreBrightnessFadeCycles() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(controller: backend)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(profile.timerIntervalMs == 34)
        #expect(profile.timerLeewayMs == 1)
        #expect(profile.anchorHoldIntervalMs == 3)
        #expect(profile.fadeSpeed == 3)
        #expect(engine.start(profile: profile))
        #expect(backend.writes.count == 1)
        #expect(backend.writes.first?.value == profile.anchorBrightness)
        #expect(backend.writes.first?.fadeSpeed == profile.fadeSpeed)

        try await Task.sleep(for: .milliseconds(20))
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed == profile.fadeSpeed })

        engine.stop()
        #expect(backend.writes.last?.value == 0.5)
    }

    @Test func savedFastCadenceProfilesMigrateToFadeWindowDefaults() {
        func stale(interruptDelay: Int, correction: Int) -> HoldProfile {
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
            veryLow: stale(interruptDelay: 1, correction: 16),
            low: stale(interruptDelay: 2, correction: 14),
            mediumLow: stale(interruptDelay: 3, correction: 12),
            calibratedAt: Date()
        )

        #expect(staleProfile.fadeProfile(for: .veryLow).timerIntervalMs == 50)
        #expect(staleProfile.fadeProfile(for: .low).timerIntervalMs == 42)
        #expect(staleProfile.fadeProfile(for: .mediumLow).timerIntervalMs == 34)
    }

    @Test func fadeProfileExpandsTimerToFitMidCycleCorrections() {
        var calibration = CalibrationProfile.legacyDefault

        calibration.updateProfile(for: .mediumLow) { profile in
            profile.correctionCount = 3
            profile.fadeDelayBeforeReanchorMs = 30
            profile.correctionSpacingMs = 10
        }

        let fade = calibration.fadeProfile(for: .mediumLow)
        // anchorHold(3) + fadeDelay(30) + (3-1)*10 + 4 = 57; cycleInterval default = 34, so timer must widen.
        #expect(fade.timerIntervalMs == 57)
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
    private(set) var writes: [(value: Double, fadeSpeed: Int32)] = []
    private var brightness: Double

    /// Tests need a stable restore point so stop behavior can be asserted.
    init(initialBrightness: Double) {
        brightness = initialBrightness
    }

    /// Reads return the last known value because the engine only needs the pre-enable restore level.
    func getBrightness() throws -> Double {
        brightness
    }

    /// Immediate writes are represented with fade speed zero, matching CoreBrightnessBackend.
    func setBrightness(_ value: Double) throws {
        try setBrightness(value, fadeSpeed: 0)
    }

    /// Recording the fade speed proves the engine is using the animated CoreBrightness off path.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        brightness = value
        writes.append((value, fadeSpeed))
    }
}
