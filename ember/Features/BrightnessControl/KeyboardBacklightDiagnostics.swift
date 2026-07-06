import Foundation

/// Hardware diagnostics for Preferences and copyable reports.
struct KeyboardBacklightDiagnostics: Equatable {
    let coreBrightnessAvailable: Bool
    let iokitKeyboardBacklightAvailable: Bool
    let highPeriod: Int?
    let lowPeriod: Int?
    let enabled: Bool?
    let currentLevel: Double?
    let isActive: Bool

    /// Labelled diagnostics value.
    struct Field: Identifiable, Equatable {
        let label: String
        let value: String
        var id: String { label }
    }

    /// Shared source for UI rows and pasteable report.
    var fields: [Field] {
        [
            Field(label: "CoreBrightness available", value: String(coreBrightnessAvailable)),
            Field(label: "IOKit kbd-backlight available", value: String(iokitKeyboardBacklightAvailable)),
            Field(label: "IOKit high-period", value: highPeriod.map(String.init) ?? "nil"),
            Field(label: "IOKit low-period", value: lowPeriod.map(String.init) ?? "nil"),
            Field(label: "IOKit enabled", value: enabled.map { $0 ? "1" : "0" } ?? "nil"),
            Field(label: "Current level", value: currentLevel.map { String(format: "%.4f", $0) } ?? "nil"),
            Field(label: "Is active", value: String(isActive)),
        ]
    }

    /// Plain-text diagnostics report.
    var report: String {
        fields.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }
}
