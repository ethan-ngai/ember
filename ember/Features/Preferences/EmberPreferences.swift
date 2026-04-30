import Foundation

/// Preferences are codable as one record so UserDefaults writes remain atomic from the app's perspective.
struct EmberPreferences: Codable, Equatable {
    var isEnabled: Bool
    var dimLevel: SubMinimumLevel
    var launchAtLogin: Bool
    var pauseOnBatterySaver: Bool
    var advancedTuningEnabled: Bool
    var calibrationProfile: CalibrationProfile
    var preferredBackend: PreferredKeyboardBacklightBackend
    var lastKnownPWMTotalPeriod: Int?
    var lastSuccessfulStrategy: SubMinimumStrategy?

    /// Explicit construction keeps defaults readable as the preference record grows.
    init(
        isEnabled: Bool,
        dimLevel: SubMinimumLevel,
        launchAtLogin: Bool,
        pauseOnBatterySaver: Bool,
        advancedTuningEnabled: Bool,
        calibrationProfile: CalibrationProfile,
        preferredBackend: PreferredKeyboardBacklightBackend,
        lastKnownPWMTotalPeriod: Int?,
        lastSuccessfulStrategy: SubMinimumStrategy?
    ) {
        self.isEnabled = isEnabled
        self.dimLevel = dimLevel
        self.launchAtLogin = launchAtLogin
        self.pauseOnBatterySaver = pauseOnBatterySaver
        self.advancedTuningEnabled = advancedTuningEnabled
        self.calibrationProfile = calibrationProfile
        self.preferredBackend = preferredBackend
        self.lastKnownPWMTotalPeriod = lastKnownPWMTotalPeriod
        self.lastSuccessfulStrategy = lastSuccessfulStrategy
    }

    /// Missing backend fields mean the user is upgrading from an older prototype, so automatic selection is safest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.defaults

        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        dimLevel = try container.decodeIfPresent(SubMinimumLevel.self, forKey: .dimLevel) ?? defaults.dimLevel
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        pauseOnBatterySaver = try container.decodeIfPresent(Bool.self, forKey: .pauseOnBatterySaver) ?? defaults.pauseOnBatterySaver
        advancedTuningEnabled = try container.decodeIfPresent(Bool.self, forKey: .advancedTuningEnabled) ?? defaults.advancedTuningEnabled
        calibrationProfile = try container.decodeIfPresent(CalibrationProfile.self, forKey: .calibrationProfile) ?? defaults.calibrationProfile
        preferredBackend = try container.decodeIfPresent(PreferredKeyboardBacklightBackend.self, forKey: .preferredBackend) ?? defaults.preferredBackend
        lastKnownPWMTotalPeriod = try container.decodeIfPresent(Int.self, forKey: .lastKnownPWMTotalPeriod)
        lastSuccessfulStrategy = try container.decodeIfPresent(SubMinimumStrategy.self, forKey: .lastSuccessfulStrategy)
    }

    /// Defaults keep the app passive on first launch because the dimming loop intentionally manipulates hardware state.
    static let defaults = EmberPreferences(
        isEnabled: false,
        dimLevel: .low,
        launchAtLogin: false,
        pauseOnBatterySaver: true,
        advancedTuningEnabled: false,
        calibrationProfile: .legacyDefault,
        preferredBackend: .automatic,
        lastKnownPWMTotalPeriod: nil,
        lastSuccessfulStrategy: nil
    )
}

/// Backend preference keeps old settings decodable while production dimming currently uses CoreBrightness only.
enum PreferredKeyboardBacklightBackend: String, Codable, Equatable, CaseIterable, Identifiable {
    case automatic
    case iokitPWM
    case coreBrightness
    case syntheticKey

    var id: String { rawValue }
}

/// Persisting the last successful strategy gives diagnostics context without breaking older preference blobs.
enum SubMinimumStrategy: String, Codable, Equatable {
    case coreBrightnessDirect
    case directPWM
    case coreBrightnessFadeLoop
    case syntheticKeyFadeLoop
}

/// Small persistence wrapper makes preference storage testable and keeps UserDefaults details out of views.
final class PreferencesStore {
    private let defaults: UserDefaults
    private let key = "ember.preferences.v1"

    /// Injecting defaults allows tests and previews to avoid touching the user's real settings.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Loading falls back instead of throwing so a corrupt preference blob cannot prevent app launch.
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

    /// Saving as JSON keeps future migrations straightforward as hardware strategy metadata changes.
    func save(_ preferences: EmberPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else {
            return
        }

        defaults.set(data, forKey: key)
    }
}
