import AppKit
import CoreGraphics
import Foundation

/// Single modifier allowed for brightness-key shortcuts.
enum KeyboardBrightnessShortcutModifier: String, CaseIterable, Codable, Identifiable {
    case option
    case command
    case control
    case shift

    var id: String { rawValue }

    /// User-facing key names match macOS shortcut labels.
    var title: String {
        switch self {
        case .option:
            "Option"
        case .command:
            "Command"
        case .control:
            "Control"
        case .shift:
            "Shift"
        }
    }

    /// SF Symbol used wherever the modifier is presented as a key.
    var systemImage: String {
        switch self {
        case .option:
            "option"
        case .command:
            "command"
        case .control:
            "control"
        case .shift:
            "shift"
        }
    }

    /// Exact modifier match prevents accidental capture of unrelated system shortcuts.
    var eventModifierFlags: NSEvent.ModifierFlags {
        switch self {
        case .option:
            .option
        case .command:
            .command
        case .control:
            .control
        case .shift:
            .shift
        }
    }
}

/// User intent decoded from the screen-brightness hardware keys.
enum KeyboardBrightnessShortcutAction {
    case decrease
    case increase

    private enum SystemKey {
        static let auxControlButtonsSubtype: Int16 = 8
        static let keyDownState = 0x0A
        static let brightnessUp = 2
        static let brightnessDown = 3
    }

    /// Filters to the selected modifier plus screen brightness keys; plain F1/F2 remain untouched.
    init?(event: NSEvent, modifier: KeyboardBrightnessShortcutModifier) {
        guard event.type == .systemDefined,
              event.subtype.rawValue == SystemKey.auxControlButtonsSubtype else {
            return nil
        }

        let modifierFlags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifierFlags == modifier.eventModifierFlags else {
            return nil
        }

        let keyCode = (event.data1 & 0xFFFF_0000) >> 16
        let keyState = (event.data1 & 0x0000_FF00) >> 8
        guard keyState == SystemKey.keyDownState else {
            return nil
        }

        switch keyCode {
        case SystemKey.brightnessDown:
            self = .decrease
        case SystemKey.brightnessUp:
            self = .increase
        default:
            return nil
        }
    }
}

/// Owns the event tap used to redirect screen brightness keys to Ember.
final class KeyboardBrightnessShortcutController {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var modifier = KeyboardBrightnessShortcutModifier.option
    private let handler: (KeyboardBrightnessShortcutAction) -> Void

    /// Handler is dispatched on the main queue to match SwiftUI model ownership.
    init(handler: @escaping (KeyboardBrightnessShortcutAction) -> Void) {
        self.handler = handler
    }

    deinit {
        stop()
    }

    /// Enables or disables interception; a false result usually means macOS permission is missing.
    @discardableResult
    func setEnabled(_ enabled: Bool, modifier: KeyboardBrightnessShortcutModifier) -> Bool {
        self.modifier = modifier

        if enabled {
            return start()
        }

        stop()
        return true
    }

    /// Session event taps can consume the system key before display brightness changes.
    private func start() -> Bool {
        if eventTap != nil {
            return true
        }

        let eventMask = CGEventMask(1 << NSEvent.EventType.systemDefined.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: Self.eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Removes the tap from the main run loop before invalidating its Mach port.
    private func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }

        if let eventTap {
            CFMachPortInvalidate(eventTap)
        }

        runLoopSource = nil
        eventTap = nil
    }

    /// Re-enables timeout-disabled taps and consumes only shortcut events Ember handles.
    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }

        let controller = Unmanaged<KeyboardBrightnessShortcutController>
            .fromOpaque(userInfo)
            .takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap = controller.eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard let nsEvent = NSEvent(cgEvent: event),
              let action = KeyboardBrightnessShortcutAction(event: nsEvent, modifier: controller.modifier) else {
            return Unmanaged.passUnretained(event)
        }

        DispatchQueue.main.async {
            controller.handler(action)
        }
        return nil
    }
}
