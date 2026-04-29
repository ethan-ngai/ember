import Foundation

/// Chooses the most capable brightness backend while keeping fallback behavior invisible to callers.
final class KeyboardBacklightController: KeyboardBrightnessBackend {
    private let primary: KeyboardBrightnessBackend
    private let fallback: KeyboardBrightnessBackend
    let activeBackendName: String

    /// Dependency injection keeps the controller usable in tests without posting real hardware events.
    init(
        primary: KeyboardBrightnessBackend = CoreBrightnessBackend(),
        fallback: KeyboardBrightnessBackend = SyntheticKeyBackend(),
        activeBackendName: String = "CoreBrightness"
    ) {
        self.primary = primary
        self.fallback = fallback
        self.activeBackendName = activeBackendName
    }

    /// Reads require a direct backend because synthetic key events have no state channel.
    func getBrightness() throws -> Double {
        try primary.getBrightness()
    }

    /// Absolute writes prefer direct control and degrade to the synthetic approximation when direct control fails.
    func setBrightness(_ value: Double) throws {
        do {
            try primary.setBrightness(value)
        } catch {
            try fallback.setBrightness(value)
        }
    }

    /// Step-up fallback is enough to interrupt a fade and restore a visible keyboard backlight level.
    func stepUp() throws {
        do {
            try primary.stepUp()
        } catch {
            try fallback.stepUp()
        }
    }

    /// Step-down fallback intentionally invokes the macOS fade path used by the sub-minimum loop.
    func stepDown() throws {
        do {
            try primary.stepDown()
        } catch {
            try fallback.stepDown()
        }
    }

    /// Turning off prefers direct control but falls back to repeated native decrement events for compatibility.
    func turnOff() throws {
        do {
            try primary.turnOff()
        } catch {
            try fallback.turnOff()
        }
    }
}
