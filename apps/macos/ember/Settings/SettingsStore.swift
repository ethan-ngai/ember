import Foundation

nonisolated struct SettingsStore {
    private static let key = "settings"
    private static let floorKey = "floorDuty"
    let defaults: UserDefaults

    /// Nil on first launch.
    func load() -> EmberSettings? {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(EmberSettings.self, from: $0) }
    }

    func save(_ settings: EmberSettings) {
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.key)
    }

    /// `DimmingEngine`'s measurement, or nil if it was made on another Mac model or macOS version.
    func loadFloorDuty(system: String = Self.system) -> Double? {
        (defaults.dictionary(forKey: Self.floorKey) as? [String: Double])?[system]
    }

    func saveFloorDuty(_ duty: Double, system: String = Self.system) {
        defaults.set([system: duty], forKey: Self.floorKey)
    }

    static var system: String {
        macModel + " " + ProcessInfo.processInfo.operatingSystemVersionString
    }

    /// Such as "Mac17,9".
    static var macModel: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [UInt8](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(decoding: model.prefix { $0 != 0 }, as: UTF8.self)
    }
}
