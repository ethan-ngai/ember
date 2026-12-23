import Foundation

/// The built-in keyboard backlight as `corebrightnessd` exposes it.
nonisolated protocol KeyboardBacklight {
    /// Duty currently driven into the LEDs, in PWM ticks; 0 when the output is gated off.
    /// This is the only reading that follows a fade; `brightness` reports the fade's target.
    var duty: Int? { get }

    /// Last requested brightness, 0...1.
    var brightness: Double? { get }

    /// Starts a linear fade. Uncommitted writes leave the user's saved brightness and ambient-light
    /// curve alone, and make the daemon ignore ambient light until the next committed write.
    func fade(to brightness: Double, milliseconds: Int, commit: Bool)

    /// An idle-dimmed backlight ignores writes, so dimming has to be off while Ember holds a level.
    /// Make a committed write before resuming it.
    func setIdleDimmingSuspended(_ suspended: Bool)

    /// Reports every change of `brightness`, whoever made it, on an arbitrary queue. Nil stops it.
    func observeBrightness(_ handler: (@Sendable (Double) -> Void)?)
}

/// Why Ember cannot control the keyboard on this Mac.
nonisolated enum BacklightProblem: Error, Equatable {
    case noBacklitKeyboard
    /// CoreBrightness is not what Ember was written for, most likely because of a macOS update.
    /// `missing` names the first thing that was not there.
    case incompatibleSystem(missing: String)
}

/// `KeyboardBacklight` backed by the private CoreBrightness client and the PWM device's registry entry.
nonisolated final class SystemKeyboardBacklight: KeyboardBacklight {
    private let client: BrightnessClient
    private let properties: BrightnessPropertyClient
    private let keyboardID: UInt64
    private let pwm: io_registry_entry_t

    init() throws(BacklightProblem) {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil
        else { throw .incompatibleSystem(missing: "CoreBrightness") }

        let object = try Self.instance(of: "KeyboardBrightnessClient", respondingTo: BrightnessClientSelectors.all)
        client = unsafeBitCast(object, to: BrightnessClient.self)

        let propertyObject = try Self.instance(
            of: "BrightnessSystemClient",
            respondingTo: [#selector(BrightnessPropertyClient.setProperty(_:key:keyboard:))]
        )
        properties = unsafeBitCast(propertyObject, to: BrightnessPropertyClient.self)

        let ids = (client.copyKeyboardBacklightIDs() as? [NSNumber] ?? []).map(\.uint64Value)
        guard let id = ids.first(where: client.isKeyboardBuiltIn) else { throw .noBacklitKeyboard }
        keyboardID = id

        pwm = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("kbd-backlight"))
        guard pwm != 0 else { throw .incompatibleSystem(missing: "kbd-backlight") }
        // `deinit` runs, and releases the entry, because everything is initialized by now.
        guard duty != nil else { throw .incompatibleSystem(missing: "kbd-backlight high-period") }
    }

    private static func instance(
        of className: String, respondingTo selectors: [Selector]
    ) throws(BacklightProblem) -> NSObject {
        guard let type = NSClassFromString(className) as? NSObject.Type else {
            throw .incompatibleSystem(missing: className)
        }
        let object = type.init()
        if let missing = selectors.first(where: { !object.responds(to: $0) }) {
            throw .incompatibleSystem(missing: "\(className) \(missing)")
        }
        return object
    }

    deinit {
        IOObjectRelease(pwm)
    }

    var duty: Int? {
        guard let ticks = property("high-period") as? Int else { return nil }
        return property("enabled") as? Bool == true ? ticks : 0
    }

    var brightness: Double? {
        Double(client.brightness(forKeyboard: keyboardID))
    }

    func fade(to brightness: Double, milliseconds: Int, commit: Bool) {
        // The daemon truncates the duration to 16 bits; longer values wrap around.
        let duration = Int32(min(max(milliseconds, 0), Int(UInt16.max)))
        _ = client.setBrightness(Float(brightness), fadeSpeed: duration, commit: commit, forKeyboard: keyboardID)
    }

    func setIdleDimmingSuspended(_ suspended: Bool) {
        if !suspended {
            // If the user was idle and came back during uncommitted writes, the daemon still considers the
            // keyboard dimmed and would go dark now, until the next time they are idle.
            _ = properties.setProperty(false as NSNumber, key: "KeyboardBacklightIdleDimActive", keyboard: keyboardID)
        }
        _ = client.suspendIdleDimming(suspended, forKeyboard: keyboardID)
    }

    func observeBrightness(_ handler: (@Sendable (Double) -> Void)?) {
        guard let handler else { return client.unregisterNotification() }
        client.registerNotification(forKeys: ["KeyboardBacklightBrightness"], keyboard: keyboardID) { _, value in
            if let brightness = value as? Double { handler(brightness) }
        }
    }

    private func property(_ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(pwm, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

/// The subset of the private `KeyboardBrightnessClient` class that Ember calls.
@objc private nonisolated protocol BrightnessClient {
    @objc(copyKeyboardBacklightIDs)
    func copyKeyboardBacklightIDs() -> NSArray?

    @objc(isKeyboardBuiltIn:)
    func isKeyboardBuiltIn(_ keyboard: UInt64) -> Bool

    @objc(brightnessForKeyboard:)
    func brightness(forKeyboard keyboard: UInt64) -> Float

    @objc(setBrightness:fadeSpeed:commit:forKeyboard:)
    func setBrightness(_ brightness: Float, fadeSpeed: Int32, commit: Bool, forKeyboard keyboard: UInt64) -> Bool

    @objc(suspendIdleDimming:forKeyboard:)
    func suspendIdleDimming(_ suspend: Bool, forKeyboard keyboard: UInt64) -> Bool

    @objc(registerNotificationForKeys:keyboardID:block:)
    func registerNotification(
        forKeys keys: NSArray, keyboard: UInt64, block: @escaping @convention(block) (AnyObject?, AnyObject?) -> Void
    )

    @objc(unregisterKeyboardNotificationBlock)
    func unregisterNotification()
}

/// The generic property interface underneath `KeyboardBrightnessClient`.
@objc private nonisolated protocol BrightnessPropertyClient {
    @objc(setProperty:withKey:keyboardID:)
    func setProperty(_ value: AnyObject, key: NSString, keyboard: UInt64) -> Bool
}

/// Checked up front so a macOS update that renames one disables Ember instead of crashing it.
private nonisolated enum BrightnessClientSelectors {
    static let all = [
        #selector(BrightnessClient.copyKeyboardBacklightIDs),
        #selector(BrightnessClient.isKeyboardBuiltIn(_:)),
        #selector(BrightnessClient.brightness(forKeyboard:)),
        #selector(BrightnessClient.setBrightness(_:fadeSpeed:commit:forKeyboard:)),
        #selector(BrightnessClient.suspendIdleDimming(_:forKeyboard:)),
        #selector(BrightnessClient.registerNotification(forKeys:keyboard:block:)),
        #selector(BrightnessClient.unregisterNotification),
    ]
}
