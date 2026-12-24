import AppKit
import IOKit.hid

final class SystemConditions {
    private(set) var met: Set<Condition>

    private let read: @MainActor () -> Set<Condition>
    private let onChange: () -> Void

    init(read: @escaping @MainActor () -> Set<Condition>, onChange: @escaping () -> Void) {
        self.read = read
        self.onChange = onChange
        met = read()
        for name in [NSApplication.didChangeScreenParametersNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.observe(name) { [weak self] in self?.refresh() }
        }
        observeKeyboards()
    }

    private func refresh() {
        let new = read()
        guard new != met else { return }
        met = new
        onChange()
    }

    static func current() -> Set<Condition> {
        var met: Set<Condition> = []
        if findExternalKeyboard() { met.insert(.externalKeyboard) }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { met.insert(.lowPowerMode) }
        let hasExternalDisplay = NSScreen.screens.contains { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return id.map { CGDisplayIsBuiltin($0) == 0 } ?? false
        }
        if hasExternalDisplay { met.insert(.externalDisplay) }
        return met
    }

    // MARK: - Keyboards

    /// Matches in the I/O Registry; opening an `IOHIDManager` would ask for Input Monitoring.
    private static var keyboardMatch: CFDictionary {
        let match = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        match[kIOPropertyMatchKey] = [
            kIOHIDPrimaryUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDPrimaryUsageKey: kHIDUsage_GD_Keyboard,
        ]
        return match
    }

    private func observeKeyboards() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)

        // The port and the iterators are never released: they live as long as the app, like this object.
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, event, Self.keyboardMatch, { context, iterator in
                guard let context else { return }
                SystemConditions.drain(iterator)
                let conditions = Unmanaged<SystemConditions>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { conditions.refresh() }
            }, context, &iterator)
            // The notification is armed only once its iterator has been emptied.
            Self.drain(iterator)
        }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private static func findExternalKeyboard() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, keyboardMatch, &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }

        var found = false
        while case let service = IOIteratorNext(iterator), service != 0 {
            let transport = IORegistryEntryCreateCFProperty(service, kIOHIDTransportKey as CFString, nil, 0)?
                .takeRetainedValue() as? String
            // Remappers such as Karabiner add virtual keyboards with other transports.
            if let transport, transport == "USB" || transport.hasPrefix("Bluetooth") { found = true }
            IOObjectRelease(service)
        }
        return found
    }
}
