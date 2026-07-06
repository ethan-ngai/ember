import Foundation

/// Backends isolate unstable macOS keyboard-light APIs from the engine that needs direct and animated writes.
protocol KeyboardBrightnessBackend {
    func getBrightness() throws -> Double
    func setBrightness(_ value: Double) throws
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws
    /// Claims the backlight while the strobe runs: the system's idle dim and ambient auto-brightness
    /// otherwise write over the fade cycle, which renders as flashes or the keyboard going dark.
    func beginExclusiveControl()
    /// Returns idle dimming and auto-brightness to their pre-claim system behavior.
    func endExclusiveControl()
}

/// Claiming is a CoreBrightness concern; simple backends and test doubles do not need to participate.
extension KeyboardBrightnessBackend {
    func beginExclusiveControl() {}
    func endExclusiveControl() {}
}

/// Shared errors keep UI status messages specific without leaking backend implementation details.
enum KeyboardBrightnessError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            reason
        }
    }
}
