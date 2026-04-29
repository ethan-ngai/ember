import Foundation

/// Backends isolate unstable macOS keyboard-light APIs from the engine that only needs simple brightness actions.
protocol KeyboardBrightnessBackend {
    func getBrightness() throws -> Double
    func setBrightness(_ value: Double) throws
    func stepUp() throws
    func stepDown() throws
    func turnOff() throws
}

/// Shared errors keep UI status messages specific without leaking backend implementation details.
enum KeyboardBrightnessError: LocalizedError {
    case unavailable(String)
    case accessibilityPermissionRequired

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            reason
        case .accessibilityPermissionRequired:
            "Accessibility permission is required for synthetic keyboard brightness events."
        }
    }
}
