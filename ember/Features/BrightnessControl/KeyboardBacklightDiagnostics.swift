import Foundation

/// Diagnostics mirror the hardware facts Ember needs before it can prefer direct PWM over fade-loop fallback behavior.
struct KeyboardBacklightDiagnostics: Equatable {
    let coreBrightnessAvailable: Bool
    let iokitKeyboardBacklightAvailable: Bool
    let highPeriod: Int?
    let lowPeriod: Int?
    let enabled: Bool?
    let activeBackend: String
    let currentLevel: Double?
    let isActive: Bool

    /// A paste-friendly report makes it easy to compare Ember against external keyboard-backlight diagnostic tools.
    var report: String {
        [
            "CoreBrightness available: \(coreBrightnessAvailable)",
            "IOKit kbd-backlight available: \(iokitKeyboardBacklightAvailable)",
            "IOKit high-period: \(highPeriod.map(String.init) ?? "nil")",
            "IOKit low-period: \(lowPeriod.map(String.init) ?? "nil")",
            "IOKit enabled: \(enabled.map { $0 ? "1" : "0" } ?? "nil")",
            "Active backend: \(activeBackend)",
            "Current level: \(currentLevel.map { String(format: "%.4f", $0) } ?? "nil")",
            "Is active: \(isActive)",
        ].joined(separator: "\n")
    }
}
