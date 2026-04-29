import Foundation
import Testing
@testable import ember

struct emberTests {

    @Test @MainActor func subMinimumEngineUsesCoalescedCoreBrightnessFadeCycles() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(controller: backend)

        let profile = SubMinimumLevel.mediumLow.coreBrightnessFadeProfile

        #expect(profile.timerIntervalMs == 12)
        #expect(profile.timerLeewayMs == 1)
        #expect(profile.anchorHoldIntervalMs == 3)
        #expect(engine.start(level: .mediumLow))
        #expect(backend.writes.count == 1)
        #expect(backend.writes.first?.value == profile.anchorBrightness)
        #expect(backend.writes.first?.fadeSpeed == 0)

        engine.stop()
        #expect(backend.writes.last?.value == 0.5)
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
