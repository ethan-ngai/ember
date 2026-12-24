import Foundation

/// Everything Ember remembers between launches.
nonisolated struct EmberSettings: Equatable {
    var level: KeyboardLevel = .native(brightness: KeyboardLevel.nativeMinimum)
    /// What macOS was showing before Ember took over; restored when it lets go. Persisted so a crash
    /// does not leave the keyboard at a level the user never chose.
    var systemBrightness = KeyboardLevel.nativeMinimum
    /// The dimmed level to return to when dimming is switched back on.
    var lastDepth: Double?
    /// The level to return to when the schedule ends; non-nil while it is in effect.
    var levelBeforeSchedule: KeyboardLevel?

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
}

nonisolated extension EmberSettings: Codable {
    /// Fills in whatever an older version did not save, instead of losing all of it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) {
            if let saved = try? container.decodeIfPresent(Value.self, forKey: key) { value = saved }
        }
        self.init()
        read(.level, &level)
        read(.systemBrightness, &systemBrightness)
        read(.lastDepth, &lastDepth)
        read(.levelBeforeSchedule, &levelBeforeSchedule)
        read(.menuBarIcon, &menuBarIcon)
        read(.idleTimeout, &idleTimeout)
        read(.wakesOnlyForTyping, &wakesOnlyForTyping)
        read(.brightnessKeyModifiers, &brightnessKeyModifiers)
        read(.hotKeys, &hotKeys)
        read(.schedule, &schedule)
        read(.reactions, &reactions)
    }
}

nonisolated enum MenuBarIcon: String, Codable, CaseIterable, Identifiable {
    case flame, sun, keyboard
    var id: Self { self }
}

nonisolated enum Condition: String, Codable, CodingKeyRepresentable, CaseIterable, Identifiable {
    case externalKeyboard, externalDisplay, lowPowerMode
    var id: Self { self }
}

/// What Ember does while a condition holds.
nonisolated enum Reaction: String, Codable, CaseIterable {
    /// Leaves the keyboard to macOS.
    case pause
    case turnOff
}

nonisolated enum ShortcutModifier: String, Codable, CaseIterable, Identifiable {
    case control, option, shift, command

    var id: Self { self }

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }
}

/// What a global keyboard shortcut does.
nonisolated enum HotKeyAction: String, Codable, CodingKeyRepresentable, CaseIterable, Identifiable {
    case toggle, brighter, dimmer
    var id: Self { self }
}

nonisolated struct HotKey: Codable, Equatable {
    /// Virtual key code, independent of the keyboard layout.
    let keyCode: UInt16
    let modifiers: Set<ShortcutModifier>
    /// The key as labelled when it was recorded.
    let label: String

    static func brightnessUp(_ modifiers: Set<ShortcutModifier>) -> HotKey {
        HotKey(keyCode: 113, modifiers: modifiers, label: "Brightness Up")
    }

    static func brightnessDown(_ modifiers: Set<ShortcutModifier>) -> HotKey {
        HotKey(keyCode: 107, modifiers: modifiers, label: "Brightness Down")
    }

    var isBrightnessKey: Bool { keyCode == 113 || keyCode == 107 }

    func isSameCombination(as other: HotKey) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

nonisolated extension Set<ShortcutModifier> {
    /// Held in addition for finer steps. Never adds up to ⇧⌥, which macOS uses with the brightness keys for
    /// finer steps of the display.
    var fineModifier: ShortcutModifier? {
        [.shift, .control, .option, .command].first { !contains($0) && union([$0]) != [.shift, .option] }
    }
}

/// A combination and what pressing it does.
nonisolated struct HotKeyBinding: Equatable {
    let hotKey: HotKey
    let action: HotKeyAction
    var isFine = false

    /// Everything to listen for, including the finer variants of the steps.
    static func all(
        brightnessKeyModifiers modifiers: Set<ShortcutModifier>, hotKeys: [HotKeyAction: HotKey]
    ) -> [HotKeyBinding] {
        var bindings = HotKeyAction.allCases.compactMap { action in
            hotKeys[action].map { HotKeyBinding(hotKey: $0, action: action) }
        }
        if !modifiers.isEmpty {
            bindings.append(HotKeyBinding(hotKey: .brightnessUp(modifiers), action: .brighter))
            bindings.append(HotKeyBinding(hotKey: .brightnessDown(modifiers), action: .dimmer))
        }
        for binding in bindings where binding.action != .toggle {
            guard let modifier = binding.hotKey.modifiers.fineModifier else { continue }
            let fine = HotKey(
                keyCode: binding.hotKey.keyCode,
                modifiers: binding.hotKey.modifiers.union([modifier]),
                label: binding.hotKey.label
            )
            // A combination the user recorded takes precedence.
            guard !bindings.contains(where: { $0.hotKey.isSameCombination(as: fine) }) else { continue }
            bindings.append(HotKeyBinding(hotKey: fine, action: binding.action, isFine: true))
        }
        return bindings
    }
}

/// When Ember changes to a level of its own accord.
nonisolated struct Schedule: Codable, Equatable {
    enum Trigger: String, Codable, CaseIterable {
        case never, hours, darkMode
    }

    var trigger = Trigger.never
    /// Minutes after local midnight; the window may cross it.
    var start = 22 * 60
    var end = 7 * 60
    var level = KeyboardLevel.standardDim

    func isActive(at date: Date, isDarkMode: Bool, calendar: Calendar = .current) -> Bool {
        switch trigger {
        case .never:
            return false
        case .darkMode:
            return isDarkMode
        case .hours:
            guard start != end else { return false }
            let time = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
            return start < end ? (start..<end).contains(time) : time >= start || time < end
        }
    }

    /// The next time the clock changes `isActive`.
    func nextBoundary(after date: Date, calendar: Calendar = .current) -> Date? {
        guard trigger == .hours, start != end else { return nil }
        return [start, end].compactMap { minutes in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                matchingPolicy: .nextTime
            )
        }.min()
    }
}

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
