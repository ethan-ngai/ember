import Foundation

/// Chooses CoreBrightness direct control without falling back to synthetic key loops that wake the system brightness HUD.
final class KeyboardBacklightController: KeyboardBrightnessBackend {
    private let primary: KeyboardBrightnessBackend
    let activeBackendName: String

    /// Dependency injection keeps the controller usable in tests while preventing hidden media-key behavior.
    init(
        primary: KeyboardBrightnessBackend = CoreBrightnessBackend(),
        activeBackendName: String = "CoreBrightness"
    ) {
        self.primary = primary
        self.activeBackendName = activeBackendName
    }

    /// Reads require a direct backend because synthetic events are intentionally excluded from production control.
    func getBrightness() throws -> Double {
        try primary.getBrightness()
    }

    /// Absolute writes stay direct-only so failures are visible instead of becoming expensive event loops.
    func setBrightness(_ value: Double) throws {
        try primary.setBrightness(value)
    }

    /// Animated writes stay in CoreBrightness so the off fade is available without invoking the macOS HUD.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        try primary.setBrightness(value, fadeSpeed: fadeSpeed)
    }

    /// Claiming must reach the CoreBrightness backend; the protocol default would silently no-op here.
    func beginExclusiveControl() {
        primary.beginExclusiveControl()
    }

    /// Restores system idle dim and auto-brightness behavior after the engine stops.
    func endExclusiveControl() {
        primary.endExclusiveControl()
    }
}
