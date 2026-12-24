import AppKit

/// Catches the display brightness keys when they are part of a shortcut.
///
/// macOS and other apps act on these keys before ordinary global shortcuts get to see them, so this has to
/// intercept them at the source, which takes the Accessibility permission. Input Monitoring only allows
/// watching, so the display would change along with the keyboard. To stay out of the way of typing, it
/// intercepts only while the modifiers of such a shortcut are held down.
final class BrightnessKeyTap {
    var bindings: [HotKeyBinding] = [] { didSet { update() } }
    /// Set while a shortcut is being recorded; gets any brightness key pressed with a modifier.
    var onRecord: ((HotKey) -> Void)? { didSet { update() } }

    private let onPress: (HotKeyBinding) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitors: [Any] = []

    init(onPress: @escaping (HotKeyBinding) -> Void) {
        self.onPress = onPress
    }

    /// Whether Ember may intercept keys. Access to only some apps, new in macOS 27.3, is not enough for that,
    /// but `AXIsProcessTrusted` accepts it.
    static var isPermitted: Bool {
        guard #available(macOS 27.3, *) else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications] as CFDictionary
        )
    }

    /// What System Settings calls the permission.
    static var permissionName: String {
        if #available(macOS 27.3, *) { "System & App Protection Override" } else { "Accessibility" }
    }

    /// Whether the user chose single apps for Ember to control, new in macOS 27.3, which does not cover the keyboard.
    static var isLimited: Bool { !isPermitted && AXIsProcessTrusted() }

    /// Makes macOS remember that Ember wants the permission. Since macOS 27.3 it no longer asks the user, except for
    /// apps with an entitlement from Apple, but offers Ember by name under the list's add button.
    static func requestPermission() {
        // Being turned down is what counts, and unlike checking for the permission, it does so every time.
        let attempt = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil
        )
        if let attempt { CFMachPortInvalidate(attempt) }
    }

    static func openPermissionSettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    /// Call again when the permission may have been granted.
    func update() {
        guard Self.isPermitted, onRecord != nil || !bindings.isEmpty else { return stop() }
        if tap == nil { start() }
        follow(NSEvent.modifierFlags)
    }

    private func start() {
        // Lives as long as the app, like this object.
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Built-in keyboards send the brightness keys as key presses, some external ones as system events.
        let types: [CGEventType] = [.keyDown, .keyUp, BrightnessKeyPress.systemEvent]
        tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<BrightnessKeyTap>.fromOpaque(context).takeUnretainedValue()
                let isConsumed = MainActor.assumeIsolated { tap.consume(event, type: type) }
                return isConsumed ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: context
        )
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)

        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] in self?.follow($0.modifierFlags) },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] in
                self?.follow($0.modifierFlags)
                return $0
            },
        ].compactMap(\.self)
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    private func follow(_ flags: NSEvent.ModifierFlags) {
        guard let tap else { return }
        let modifiers = Set(flags)
        let isNeeded = onRecord != nil || bindings.contains { $0.hotKey.modifiers == modifiers }
        if CGEvent.tapIsEnabled(tap: tap) != isNeeded { CGEvent.tapEnable(tap: tap, enable: isNeeded) }
    }

    private func consume(_ event: CGEvent, type: CGEventType) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            follow(NSEvent.modifierFlags)
            return false
        }
        guard let press = BrightnessKeyPress(event: event, type: type) else { return false }
        if let onRecord {
            guard !press.hotKey.modifiers.isEmpty else { return false }
            if press.isDown { onRecord(press.hotKey) }
            return true
        }
        guard let binding = bindings.first(where: { $0.hotKey.isSameCombination(as: press.hotKey) }) else {
            return false
        }
        // Key-ups are swallowed too, so no other app sees half a key press.
        if press.isDown { onPress(binding) }
        return true
    }
}

struct BrightnessKeyPress: Equatable {
    /// `NSEvent.EventType.systemDefined`, which Core Graphics does not name.
    static let systemEvent = CGEventType(rawValue: 14)!

    let hotKey: HotKey
    let isDown: Bool

    init?(event: CGEvent, type: CGEventType) {
        let isUp: Bool
        switch type {
        case .keyDown, .keyUp:
            switch UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)) {
            case HotKey.brightnessUpKeyCode, 144: isUp = true
            case HotKey.brightnessDownKeyCode, 145: isUp = false
            default: return nil
            }
            isDown = type == .keyDown
        case Self.systemEvent:
            // From IOKit/hidsystem: NX_SUBTYPE_AUX_CONTROL_BUTTONS, NX_KEYTYPE_BRIGHTNESS_UP/DOWN, NX_KEYDOWN.
            guard let event = NSEvent(cgEvent: event), event.subtype.rawValue == 8 else { return nil }
            switch event.data1 >> 16 {
            case 2: isUp = true
            case 3: isUp = false
            default: return nil
            }
            isDown = (event.data1 >> 8) & 0xFF == 0x0A
        default:
            return nil
        }
        let modifiers = Set(NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)))
        hotKey = isUp ? .brightnessUp(modifiers) : .brightnessDown(modifiers)
    }
}

extension Set<ShortcutModifier> {
    init(_ flags: NSEvent.ModifierFlags) {
        self = Set(ShortcutModifier.allCases.filter { flags.contains($0.flags) })
    }
}
