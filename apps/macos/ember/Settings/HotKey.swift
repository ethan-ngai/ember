import Carbon.HIToolbox
import Foundation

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

    /// The brightness keys of built-in keyboards arrive as these.
    static let brightnessUpKeyCode = UInt16(kVK_F15)
    static let brightnessDownKeyCode = UInt16(kVK_F14)

    static func brightnessUp(_ modifiers: Set<ShortcutModifier>) -> HotKey {
        HotKey(keyCode: brightnessUpKeyCode, modifiers: modifiers, label: "Brightness Up")
    }

    static func brightnessDown(_ modifiers: Set<ShortcutModifier>) -> HotKey {
        HotKey(keyCode: brightnessDownKeyCode, modifiers: modifiers, label: "Brightness Down")
    }

    var isBrightnessKey: Bool { keyCode == Self.brightnessUpKeyCode || keyCode == Self.brightnessDownKeyCode }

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
