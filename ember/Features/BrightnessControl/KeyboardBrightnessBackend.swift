import Foundation

/// Backends isolate unstable macOS keyboard-light APIs from the engine that needs direct and animated writes.
protocol KeyboardBrightnessBackend {
    func getBrightness() throws -> Double
    func setBrightness(_ value: Double) throws
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws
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
