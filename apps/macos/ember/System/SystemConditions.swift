import AppKit
import IOKit.hid

/// Watches the hardware and power state that Ember's pause rules depend on.
final class SystemConditions {
    private(set) var hasExternalKeyboard = false
    private(set) var hasExternalDisplay = false
    private(set) var isLowPowerMode = false

    private let onChange: () -> Void
    private var keyboardNotifications: IONotificationPortRef?
    private var keyboardIterators: [io_iterator_t] = []

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        observe(NSApplication.didChangeScreenParametersNotification)
        observe(.NSProcessInfoPowerStateDidChange)
        observeKeyboards()
        read()
    }

    func isMet(_ condition: Condition) -> Bool {
        switch condition {
        case .externalKeyboard: hasExternalKeyboard
        case .externalDisplay: hasExternalDisplay
        case .lowPowerMode: isLowPowerMode
        }
    }

    private func observe(_ name: Notification.Name) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        let old = (hasExternalKeyboard, hasExternalDisplay, isLowPowerMode)
        read()
        if old != (hasExternalKeyboard, hasExternalDisplay, isLowPowerMode) { onChange() }
    }

    private func read() {
        hasExternalKeyboard = Self.findExternalKeyboard()
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        hasExternalDisplay = NSScreen.screens.contains { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return id.map { CGDisplayIsBuiltin($0) == 0 } ?? false
        }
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
        keyboardNotifications = port
        IONotificationPortSetDispatchQueue(port, .main)

        // Lives as long as the app, like this object.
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
            keyboardIterators.append(iterator)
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
