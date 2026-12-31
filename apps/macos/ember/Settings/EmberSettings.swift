import Foundation

nonisolated struct EmberSettings: Equatable {
    var brightness = Brightness.fixed(.native(brightness: KeyboardLevel.nativeMinimum))
    /// What macOS was showing before Ember took over; restored when it lets go. Persisted so a crash
    /// does not leave the keyboard at a level the user never chose.
    var systemBrightness = KeyboardLevel.nativeMinimum
    /// What to return to when dimming is switched back on.
    var lastDimming: Dimming?
    /// What to return to when the schedule ends; non-nil while it is in effect.
    var brightnessBeforeSchedule: Brightness?
    /// Read with `curve(for:)`.
    var curves: [LightSource: LightCurve] = [:]

    var menuBarIcon = MenuBarIcon.flame
    /// Seconds without input before the keys go dark; nil keeps them lit.
    var idleTimeout: Double?
    /// Keeps idle keys dark while only the pointer is used.
    var wakesOnlyForTyping = false

    /// Held with the display brightness keys to change the keyboard instead; empty leaves those keys alone.
    var brightnessKeyModifiers: Set<ShortcutModifier> = [.command]
    /// The user's own shortcuts, which work alongside the brightness keys.
    var hotKeys: [HotKeyAction: HotKey] = [:]
    var schedule = Schedule()
    /// Conditions without an entry change nothing.
    var reactions: [Condition: Reaction] = [:]

    func curve(for source: LightSource) -> LightCurve { curves[source] ?? .standard(for: source) }
}

nonisolated extension EmberSettings: Codable {
    /// Up to 1.0.3 the brightness was always a level.
    private enum OldKeys: CodingKey { case level, lastDepth, levelBeforeSchedule }

    /// Fills in whatever an older version did not save, instead of losing all of it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) {
            if let saved = try? container.decodeIfPresent(Value.self, forKey: key) { value = saved }
        }
        self.init()
        let old = try decoder.container(keyedBy: OldKeys.self)
        if let level = try? old.decode(KeyboardLevel.self, forKey: .level) { brightness = .fixed(level) }
        lastDimming = (try? old.decode(Double.self, forKey: .lastDepth)).map(Dimming.fixed)
        brightnessBeforeSchedule = (try? old.decode(KeyboardLevel.self, forKey: .levelBeforeSchedule))
            .map(Brightness.fixed)
        read(.brightness, &brightness)
        read(.systemBrightness, &systemBrightness)
        read(.lastDimming, &lastDimming)
        read(.brightnessBeforeSchedule, &brightnessBeforeSchedule)
        read(.curves, &curves)
        read(.menuBarIcon, &menuBarIcon)
        read(.idleTimeout, &idleTimeout)
        read(.wakesOnlyForTyping, &wakesOnlyForTyping)
        read(.brightnessKeyModifiers, &brightnessKeyModifiers)
        read(.hotKeys, &hotKeys)
        read(.schedule, &schedule)
        read(.reactions, &reactions)
    }
}

nonisolated enum MenuBarIcon: String, Codable, CaseIterable {
    case flame, sun, keyboard
}

nonisolated enum Condition: String, Codable, CodingKeyRepresentable, CaseIterable {
    case externalKeyboard, externalDisplay, lowPowerMode
}

nonisolated enum Reaction: String, Codable, CaseIterable {
    /// Leaves the keyboard to macOS.
    case pause
    case turnOff
}
