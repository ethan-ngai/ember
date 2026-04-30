import Darwin
import Foundation
import ObjectiveC

/// CoreBrightness gives Ember direct keyboard-backlight writes without posting media-key events or showing the system HUD.
final class CoreBrightnessBackend: KeyboardBrightnessBackend {
    private typealias CopyKeyboardIDsFunction = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias ReadKeyboardBrightnessFunction = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias WriteKeyboardBrightnessFunction = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool

    private enum SelectorName {
        static let copyKeyboardBacklightIDs = "copyKeyboardBacklightIDs"
        static let brightnessForKeyboard = "brightnessForKeyboard:"
        static let backlightLevelForKeyboard = "backlightLevelForKeyboard:"
        static let setBrightness = "setBrightness:fadeSpeed:commit:forKeyboard:"
    }

    private let frameworkHandle: UnsafeMutableRawPointer?
    private let client: AnyObject?
    private let keyboardID: UInt64?
    private let copyKeyboardIDs: CopyKeyboardIDsFunction?
    private let readBrightness: ReadKeyboardBrightnessFunction?
    private let readBacklightLevel: ReadKeyboardBrightnessFunction?
    private let writeBrightness: WriteKeyboardBrightnessFunction?
    private let accessQueue = DispatchQueue(label: "com.ethanngai.ember.corebrightness", qos: .userInteractive)

    /// Runtime lookup keeps the private API isolated so missing symbols fail cleanly on unsupported macOS builds.
    init() {
        frameworkHandle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard frameworkHandle != nil, let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            client = nil
            keyboardID = nil
            copyKeyboardIDs = nil
            readBrightness = nil
            readBacklightLevel = nil
            writeBrightness = nil
            return
        }

        let instance = clientClass.init()
        client = instance
        copyKeyboardIDs = Self.function(named: SelectorName.copyKeyboardBacklightIDs, on: clientClass)
        readBrightness = Self.function(named: SelectorName.brightnessForKeyboard, on: clientClass)
        readBacklightLevel = Self.function(named: SelectorName.backlightLevelForKeyboard, on: clientClass)
        writeBrightness = Self.function(named: SelectorName.setBrightness, on: clientClass)
        keyboardID = Self.firstKeyboardID(client: instance, copyKeyboardIDs: copyKeyboardIDs)
    }

    deinit {
        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
    }

    /// Reads use the user-facing CoreBrightness brightness value because this is the same surface writes target.
    func getBrightness() throws -> Double {
        try accessQueue.sync {
            guard let client, let keyboardID, let readBrightness else {
                throw unavailable()
            }

            return Double(readBrightness(client, NSSelectorFromString(SelectorName.brightnessForKeyboard), keyboardID))
        }
    }

    /// Direct writes commit immediately to avoid animation timers when the caller wants an absolute level.
    func setBrightness(_ value: Double) throws {
        try setBrightness(value, fadeSpeed: 0)
    }

    /// Animated writes let Ember enter the keyboard off-fade without posting native brightness-key events.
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

    /// Backlight level is kept available for diagnostics and future hardware-specific tuning.
    func getBacklightLevel() throws -> Double {
        try accessQueue.sync {
            guard let client, let keyboardID, let readBacklightLevel else {
                throw unavailable()
            }

            return Double(readBacklightLevel(client, NSSelectorFromString(SelectorName.backlightLevelForKeyboard), keyboardID))
        }
    }

    /// Unsupported CoreBrightness states fail visibly instead of falling back to synthetic key loops.
    private func unavailable() -> KeyboardBrightnessError {
        if frameworkHandle == nil {
            return .unavailable("CoreBrightness.framework is not available on this system.")
        }

        return .unavailable("CoreBrightness keyboard control unavailable.")
    }

    /// IMP extraction avoids compile-time linkage against private framework headers.
    private static func function<T>(named name: String, on clientClass: NSObject.Type) -> T? {
        guard let method = class_getInstanceMethod(clientClass, NSSelectorFromString(name)) else {
            return nil
        }

        return unsafeBitCast(method_getImplementation(method), to: T.self)
    }

    /// CoreBrightness can expose multiple keyboard IDs; Ember targets the first reported backlight device.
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
