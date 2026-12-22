import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts. Carbon's API is old, but the only one that needs no permission.
final class HotKeyCenter {
    private let onPress: (HotKeyBinding) -> Void
    private var bindings: [HotKeyBinding] = []
    private var registered: [EventHotKeyRef] = []

    init(onPress: @escaping (HotKeyBinding) -> Void) {
        self.onPress = onPress
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Lives as long as the app, like this object.
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            let index = Int(id.id)
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if center.bindings.indices.contains(index) { center.onPress(center.bindings[index]) }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Replaces all shortcuts.
    func register(_ bindings: [HotKeyBinding]) {
        registered.forEach { UnregisterEventHotKey($0) }
        self.bindings = bindings
        registered = bindings.enumerated().compactMap { index, binding in
            let hotKey = binding.hotKey
            let modifiers = hotKey.modifiers.reduce(0) { $0 | $1.carbonFlag }
            let id = EventHotKeyID(signature: 0x454D_4252, id: UInt32(index)) // "EMBR"
            var reference: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(hotKey.keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &reference
            )
            return reference
        }
    }
}

extension HotKey {
    /// Nil for combinations that would get in the way of typing.
    init?(event: NSEvent) {
        let modifiers = Set(event.modifierFlags)
        let isFunctionKey = Self.functionKeys[Int(event.keyCode)] != nil
        guard isFunctionKey || !modifiers.isDisjoint(with: [.control, .option, .command]) else { return nil }

        // Without modifiers applied, so that ⌥E is labelled E rather than ´.
        let character = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        let label = Self.functionKeys[Int(event.keyCode)] ?? Self.namedKeys[Int(event.keyCode)] ?? character
        guard !label.isEmpty else { return nil }
        self.init(keyCode: event.keyCode, modifiers: modifiers, label: label)
    }

    private static let functionKeys = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]

    private static let namedKeys = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
    ]
}

extension ShortcutModifier {
    var flags: NSEvent.ModifierFlags {
        switch self {
        case .control: .control
        case .option: .option
        case .shift: .shift
        case .command: .command
        }
    }

    fileprivate var carbonFlag: Int {
        switch self {
        case .control: controlKey
        case .option: optionKey
        case .shift: shiftKey
        case .command: cmdKey
        }
    }
}
