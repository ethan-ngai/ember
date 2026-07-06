import Foundation

/// Codable preference record stored as one UserDefaults blob.
struct EmberPreferences: Codable, Equatable {
    /// Continuous 0...1 brightness position spanning sub-minimum and normal ranges.
    var brightnessPosition: Double
    var launchAtLogin: Bool
    var pauseOnBatterySaver: Bool
    /// Hardware-key interception is opt-in; it may require macOS Input Monitoring approval.
    var keyboardBrightnessShortcutsEnabled: Bool
    /// User-chosen modifier avoids stealing a system key combination they already use.
    var keyboardBrightnessShortcutModifier: KeyboardBrightnessShortcutModifier

    /// True when the slider is below the hardware-supported minimum.
    var isSubMinimum: Bool {
        UserBrightnessRange.isSubMinimum(brightnessPosition)
    }

    /// First launch avoids entering the hidden range until the user moves the slider.
    static let defaults = EmberPreferences(
        brightnessPosition: UserBrightnessRange.subMinimumSliderUpperBound,
        launchAtLogin: false,
        pauseOnBatterySaver: true,
        keyboardBrightnessShortcutsEnabled: false,
        keyboardBrightnessShortcutModifier: .option
    )

    init(
        brightnessPosition: Double,
        launchAtLogin: Bool,
        pauseOnBatterySaver: Bool,
        keyboardBrightnessShortcutsEnabled: Bool,
        keyboardBrightnessShortcutModifier: KeyboardBrightnessShortcutModifier
    ) {
        self.brightnessPosition = UserBrightnessRange.clamped(brightnessPosition)
        self.launchAtLogin = launchAtLogin
        self.pauseOnBatterySaver = pauseOnBatterySaver
        self.keyboardBrightnessShortcutsEnabled = keyboardBrightnessShortcutsEnabled
        self.keyboardBrightnessShortcutModifier = keyboardBrightnessShortcutModifier
    }

    private enum CodingKeys: String, CodingKey {
        case brightnessPosition
        case dimLevelPosition
        case isEnabled
        case launchAtLogin
        case pauseOnBatterySaver
        case keyboardBrightnessShortcutsEnabled
        case keyboardBrightnessShortcutModifier
    }

    /// Tolerates older blobs with extra keys and missing newer fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.defaults

        if let brightnessPosition = try container.decodeIfPresent(Double.self, forKey: .brightnessPosition) {
            self.brightnessPosition = UserBrightnessRange.clamped(brightnessPosition)
        } else if let dimLevelPosition = try container.decodeIfPresent(Double.self, forKey: .dimLevelPosition),
                  try container.decodeIfPresent(Bool.self, forKey: .isEnabled) == true {
            self.brightnessPosition = UserBrightnessRange.subMinimumSliderUpperBound
                * UserBrightnessRange.clamped(dimLevelPosition)
        } else {
            self.brightnessPosition = defaults.brightnessPosition
        }

        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        pauseOnBatterySaver = try container.decodeIfPresent(Bool.self, forKey: .pauseOnBatterySaver) ?? defaults.pauseOnBatterySaver
        keyboardBrightnessShortcutsEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .keyboardBrightnessShortcutsEnabled)
            ?? defaults.keyboardBrightnessShortcutsEnabled
        keyboardBrightnessShortcutModifier =
            try container.decodeIfPresent(
                KeyboardBrightnessShortcutModifier.self,
                forKey: .keyboardBrightnessShortcutModifier
            ) ?? defaults.keyboardBrightnessShortcutModifier
    }

    /// Writes only the current schema; legacy keys are accepted only for migration.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(brightnessPosition, forKey: .brightnessPosition)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(pauseOnBatterySaver, forKey: .pauseOnBatterySaver)
        try container.encode(keyboardBrightnessShortcutsEnabled, forKey: .keyboardBrightnessShortcutsEnabled)
        try container.encode(keyboardBrightnessShortcutModifier, forKey: .keyboardBrightnessShortcutModifier)
    }
}

/// Testable UserDefaults persistence wrapper.
final class PreferencesStore {
    private let defaults: UserDefaults
    private let key = "ember.preferences.v1"

    /// Injectable defaults for tests and previews.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Startup uses this to avoid writing an arbitrary default over current hardware state.
    var hasSavedPreferences: Bool {
        defaults.data(forKey: key) != nil
    }

    /// Falls back on corrupt preference data.
    func load() -> EmberPreferences {
        guard let data = defaults.data(forKey: key) else {
            return .defaults
        }

        do {
            return try JSONDecoder().decode(EmberPreferences.self, from: data)
        } catch {
            return .defaults
        }
    }

    /// JSON encoding for migration-friendly storage.
    func save(_ preferences: EmberPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else {
            return
        }

        defaults.set(data, forKey: key)
    }
}
