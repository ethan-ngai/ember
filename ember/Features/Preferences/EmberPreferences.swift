import Foundation

/// Codable preference record stored as one UserDefaults blob.
struct EmberPreferences: Codable, Equatable {
    /// Continuous 0...1 brightness position spanning sub-minimum and normal ranges.
    var brightnessPosition: Double
    /// Last explicit preset choice; nil means the user manually positioned the slider.
    var selectedPreset: KeyboardBrightnessPreset?
    var launchAtLogin: Bool
    var pauseOnBatterySaver: Bool
    /// Hardware-key interception is opt-in; it may require macOS Input Monitoring approval.
    var keyboardBrightnessShortcutsEnabled: Bool
    /// User-chosen modifier avoids stealing a system key combination they already use.
    var keyboardBrightnessShortcutModifier: KeyboardBrightnessShortcutModifier
    /// Runtime automation rules stored with the rest of the user-facing preferences.
    var automation: EmberAutomationPreferences

    /// True when the slider is below the hardware-supported minimum.
    var isSubMinimum: Bool {
        UserBrightnessRange.isSubMinimum(brightnessPosition)
    }

    /// First launch avoids entering the hidden range until the user moves the slider.
    static let defaults = EmberPreferences(
        brightnessPosition: KeyboardBrightnessPreset.standard.brightnessPosition,
        selectedPreset: .standard,
        launchAtLogin: false,
        pauseOnBatterySaver: true,
        keyboardBrightnessShortcutsEnabled: false,
        keyboardBrightnessShortcutModifier: .option,
        automation: .defaults
    )

    init(
        brightnessPosition: Double,
        selectedPreset: KeyboardBrightnessPreset?,
        launchAtLogin: Bool,
        pauseOnBatterySaver: Bool,
        keyboardBrightnessShortcutsEnabled: Bool,
        keyboardBrightnessShortcutModifier: KeyboardBrightnessShortcutModifier,
        automation: EmberAutomationPreferences
    ) {
        self.brightnessPosition = UserBrightnessRange.clamped(brightnessPosition)
        self.selectedPreset = selectedPreset
        self.launchAtLogin = launchAtLogin
        self.pauseOnBatterySaver = pauseOnBatterySaver
        self.keyboardBrightnessShortcutsEnabled = keyboardBrightnessShortcutsEnabled
        self.keyboardBrightnessShortcutModifier = keyboardBrightnessShortcutModifier
        self.automation = automation
    }

    private enum CodingKeys: String, CodingKey {
        case brightnessPosition
        case selectedPreset
        case dimLevelPosition
        case isEnabled
        case launchAtLogin
        case pauseOnBatterySaver
        case keyboardBrightnessShortcutsEnabled
        case keyboardBrightnessShortcutModifier
        case automation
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

        selectedPreset = try container.decodeIfPresent(KeyboardBrightnessPreset.self, forKey: .selectedPreset)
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
        automation = try container.decodeIfPresent(EmberAutomationPreferences.self, forKey: .automation)
            ?? defaults.automation
    }

    /// Writes only the current schema; legacy keys are accepted only for migration.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(brightnessPosition, forKey: .brightnessPosition)
        try container.encodeIfPresent(selectedPreset, forKey: .selectedPreset)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(pauseOnBatterySaver, forKey: .pauseOnBatterySaver)
        try container.encode(keyboardBrightnessShortcutsEnabled, forKey: .keyboardBrightnessShortcutsEnabled)
        try container.encode(keyboardBrightnessShortcutModifier, forKey: .keyboardBrightnessShortcutModifier)
        try container.encode(automation, forKey: .automation)
    }
}

/// Time-of-day value that avoids calendar and timezone churn in UserDefaults.
struct EmberAutomationTime: Codable, Equatable, Hashable {
    /// Minutes since local midnight; compact storage and stable DatePicker bridging.
    var minutesAfterMidnight: Int

    private enum CodingKeys: String, CodingKey {
        case minutesAfterMidnight
    }

    /// Clamp external or legacy values before they reach scheduling logic.
    init(minutesAfterMidnight: Int) {
        self.minutesAfterMidnight = min(max(minutesAfterMidnight, 0), 1_439)
    }

    /// User-facing defaults use whole hours to avoid surprising first-run schedules.
    init(hour: Int, minute: Int = 0) {
        self.init(minutesAfterMidnight: hour * 60 + minute)
    }

    /// Localized short label for compact settings rows.
    var title: String {
        let date = Calendar.current.startOfDay(for: Date())
            .addingTimeInterval(TimeInterval(minutesAfterMidnight * 60))
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Decoding goes through the clamping initializer for migration tolerance.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(minutesAfterMidnight: try container.decode(Int.self, forKey: .minutesAfterMidnight))
    }

    /// Encoding keeps the field named for readable preference blobs.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(minutesAfterMidnight, forKey: .minutesAfterMidnight)
    }
}

/// Optional automation rules; disabled by default to preserve explicit user control.
struct EmberAutomationPreferences: Codable, Equatable {
    var disableOnExternalKeyboard: Bool
    var disableOnExternalDisplay: Bool
    var enableOnSleepMode: Bool
    var sleepModePreset: KeyboardBrightnessPreset
    var enableDuringTimeRange: Bool
    var timeRangePreset: KeyboardBrightnessPreset
    var startTime: EmberAutomationTime
    var endTime: EmberAutomationTime

    /// Conservative defaults avoid changing runtime behavior until the user opts in.
    static let defaults = EmberAutomationPreferences(
        disableOnExternalKeyboard: false,
        disableOnExternalDisplay: false,
        enableOnSleepMode: false,
        sleepModePreset: .minimum,
        enableDuringTimeRange: false,
        timeRangePreset: .dim,
        startTime: EmberAutomationTime(hour: 22),
        endTime: EmberAutomationTime(hour: 7)
    )

    /// True when the current local clock lies inside the configured range, including overnight spans.
    func contains(date: Date, calendar: Calendar = .current) -> Bool {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let current = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let start = startTime.minutesAfterMidnight
        let end = endTime.minutesAfterMidnight

        if start == end {
            return true
        }

        if start < end {
            return current >= start && current < end
        }

        return current >= start || current < end
    }

    /// Next start or end transition; callers can sleep until automation can change state.
    func nextTimeBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enableDuringTimeRange, startTime != endTime else {
            return nil
        }

        let startBoundary = nextDate(for: startTime, after: date, calendar: calendar)
        let endBoundary = nextDate(for: endTime, after: date, calendar: calendar)

        return min(startBoundary, endBoundary)
    }

    /// Builds a future local date from stored wall-clock minutes.
    private func nextDate(
        for time: EmberAutomationTime,
        after date: Date,
        calendar: Calendar
    ) -> Date {
        let hour = time.minutesAfterMidnight / 60
        let minute = time.minutesAfterMidnight % 60
        let today = calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: date
        ) ?? date

        if today > date {
            return today
        }

        return calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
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
