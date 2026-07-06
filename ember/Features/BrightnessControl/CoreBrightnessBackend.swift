import Darwin
import Foundation
import IOKit.pwr_mgt
import ObjectiveC

/// Direct CoreBrightness keyboard-backlight writes, without media-key events or HUD.
final class CoreBrightnessBackend: KeyboardBrightnessBackend {
    private typealias CopyKeyboardIDsFunction = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias ReadKeyboardBrightnessFunction = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias WriteKeyboardBrightnessFunction = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool
    private typealias SetFlagForKeyboardFunction = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool
    private typealias QueryKeyboardFunction = @convention(c) (AnyObject, Selector, UInt64) -> Bool

    private enum SelectorName {
        static let copyKeyboardBacklightIDs = "copyKeyboardBacklightIDs"
        static let brightnessForKeyboard = "brightnessForKeyboard:"
        static let setBrightness = "setBrightness:fadeSpeed:commit:forKeyboard:"
        static let suspendIdleDimming = "suspendIdleDimming:forKeyboard:"
        static let enableAutoBrightness = "enableAutoBrightness:forKeyboard:"
        static let isAutoBrightnessEnabled = "isAutoBrightnessEnabledForKeyboard:"
    }

    private let frameworkHandle: UnsafeMutableRawPointer?
    private let client: AnyObject?
    private let keyboardID: UInt64?
    private let copyKeyboardIDs: CopyKeyboardIDsFunction?
    private let readBrightness: ReadKeyboardBrightnessFunction?
    private let writeBrightness: WriteKeyboardBrightnessFunction?
    private let suspendIdleDimming: SetFlagForKeyboardFunction?
    private let enableAutoBrightness: SetFlagForKeyboardFunction?
    private let isAutoBrightnessEnabled: QueryKeyboardFunction?
    private var autoBrightnessToRestore: Bool?
    private let accessQueue = DispatchQueue(label: "com.ethanngai.ember.corebrightness", qos: .userInteractive)

    /// Runtime lookup isolates private API failures.
    init() {
        frameworkHandle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard frameworkHandle != nil, let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            client = nil
            keyboardID = nil
            copyKeyboardIDs = nil
            readBrightness = nil
            writeBrightness = nil
            suspendIdleDimming = nil
            enableAutoBrightness = nil
            isAutoBrightnessEnabled = nil
            return
        }

        let instance = clientClass.init()
        client = instance
        copyKeyboardIDs = Self.function(named: SelectorName.copyKeyboardBacklightIDs, on: clientClass)
        readBrightness = Self.function(named: SelectorName.brightnessForKeyboard, on: clientClass)
        writeBrightness = Self.function(named: SelectorName.setBrightness, on: clientClass)
        suspendIdleDimming = Self.function(named: SelectorName.suspendIdleDimming, on: clientClass)
        enableAutoBrightness = Self.function(named: SelectorName.enableAutoBrightness, on: clientClass)
        isAutoBrightnessEnabled = Self.function(named: SelectorName.isAutoBrightnessEnabled, on: clientClass)
        keyboardID = Self.firstKeyboardID(client: instance, copyKeyboardIDs: copyKeyboardIDs)
    }

    deinit {
        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
    }

    /// Reads the same CoreBrightness surface used for writes.
    func getBrightness() throws -> Double {
        try accessQueue.sync {
            guard let client, let keyboardID, let readBrightness else {
                throw unavailable()
            }

            return Double(readBrightness(client, NSSelectorFromString(SelectorName.brightnessForKeyboard), keyboardID))
        }
    }

    /// Immediate commit, no animation timer.
    func setBrightness(_ value: Double) throws {
        try setBrightness(value, fadeSpeed: 0)
    }

    /// Animated CoreBrightness write.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        try accessQueue.sync {
            guard let client, let keyboardID, let writeBrightness else {
                throw unavailable()
            }

            let clamped = Float(min(max(value, 0), 1))
            let didWrite = writeBrightness(
                client,
                NSSelectorFromString(SelectorName.setBrightness),
                clamped,
                fadeSpeed,
                true,
                keyboardID
            )

            guard didWrite else {
                throw KeyboardBrightnessError.unavailable("CoreBrightness rejected the keyboard brightness write.")
            }
        }
    }

    /// Suspends system writers that interfere with fade cycles.
    func beginExclusiveControl() {
        accessQueue.sync {
            guard let client, let keyboardID else {
                return
            }

            // Lift idle-dim before suspension; dimmed backlights ignore writes.
            var assertionID = IOPMAssertionID(0)
            IOPMAssertionDeclareUserActivity("Ember keyboard dimming" as CFString, kIOPMUserActiveLocal, &assertionID)

            if autoBrightnessToRestore == nil, let isAutoBrightnessEnabled {
                autoBrightnessToRestore = isAutoBrightnessEnabled(
                    client,
                    NSSelectorFromString(SelectorName.isAutoBrightnessEnabled),
                    keyboardID
                )
            }

            _ = suspendIdleDimming?(client, NSSelectorFromString(SelectorName.suspendIdleDimming), true, keyboardID)
            _ = enableAutoBrightness?(client, NSSelectorFromString(SelectorName.enableAutoBrightness), false, keyboardID)
        }
    }

    /// Restores idle dimming and prior auto-brightness preference.
    func endExclusiveControl() {
        accessQueue.sync {
            guard let client, let keyboardID else {
                return
            }

            _ = suspendIdleDimming?(client, NSSelectorFromString(SelectorName.suspendIdleDimming), false, keyboardID)
            if let restore = autoBrightnessToRestore {
                _ = enableAutoBrightness?(client, NSSelectorFromString(SelectorName.enableAutoBrightness), restore, keyboardID)
                autoBrightnessToRestore = nil
            }
        }
    }

    /// CoreBrightness failures stay explicit; no synthetic key fallback.
    private func unavailable() -> KeyboardBrightnessError {
        if frameworkHandle == nil {
            return .unavailable("CoreBrightness.framework is not available on this system.")
        }

        return .unavailable("CoreBrightness keyboard control unavailable.")
    }

    /// IMP extraction without private framework headers.
    private static func function<T>(named name: String, on clientClass: NSObject.Type) -> T? {
        guard let method = class_getInstanceMethod(clientClass, NSSelectorFromString(name)) else {
            return nil
        }

        return unsafeBitCast(method_getImplementation(method), to: T.self)
    }

    /// First reported keyboard backlight device.
    private static func firstKeyboardID(
        client: AnyObject,
        copyKeyboardIDs: CopyKeyboardIDsFunction?
    ) -> UInt64? {
        guard let copyKeyboardIDs else {
            return nil
        }

        guard let unmanagedIDs = copyKeyboardIDs(client, NSSelectorFromString(SelectorName.copyKeyboardBacklightIDs)) else {
            return nil
        }

        let ids = unmanagedIDs.takeRetainedValue()
        guard let array = ids as? NSArray else {
            return nil
        }

        return (array.firstObject as? NSNumber)?.uint64Value
    }
}
