import Foundation

/// Isolates unstable macOS keyboard-light APIs from direct and animated writes.
protocol KeyboardBrightnessBackend {
    func getBrightness() throws -> Double
    func setBrightness(_ value: Double) throws
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws
    /// Claims the backlight from idle dim and ambient auto-brightness writers.
    func beginExclusiveControl()
    /// Restores pre-claim system behavior.
    func endExclusiveControl()
}

/// Default no-op for simple backends and test doubles.
extension KeyboardBrightnessBackend {
    func beginExclusiveControl() {}
    func endExclusiveControl() {}
}

/// User-facing backend failures.
enum KeyboardBrightnessError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            reason
        }
    }
}
