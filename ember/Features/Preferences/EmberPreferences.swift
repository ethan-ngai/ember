import Foundation

/// Codable preference record stored as one UserDefaults blob.
struct EmberPreferences: Codable, Equatable {
    var isEnabled: Bool
    /// Continuous 0...1 dim position.
    var dimLevelPosition: Double
    var launchAtLogin: Bool
    var pauseOnBatterySaver: Bool

    /// Closest named anchor for picker and status labels.
    var dimLevel: SubMinimumLevel {
        SubMinimumLevel.nearest(position: dimLevelPosition)
    }

    /// Passive first-launch defaults.
    static let defaults = EmberPreferences(
        isEnabled: false,
        dimLevelPosition: SubMinimumLevel.level4.position,
        launchAtLogin: false,
        pauseOnBatterySaver: true
    )

    init(isEnabled: Bool, dimLevelPosition: Double, launchAtLogin: Bool, pauseOnBatterySaver: Bool) {
        self.isEnabled = isEnabled
        self.dimLevelPosition = dimLevelPosition
        self.launchAtLogin = launchAtLogin
        self.pauseOnBatterySaver = pauseOnBatterySaver
    }

    /// Tolerates older blobs with extra keys and missing newer fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.defaults

        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        dimLevelPosition = try container.decodeIfPresent(Double.self, forKey: .dimLevelPosition) ?? defaults.dimLevelPosition
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        pauseOnBatterySaver = try container.decodeIfPresent(Bool.self, forKey: .pauseOnBatterySaver) ?? defaults.pauseOnBatterySaver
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
