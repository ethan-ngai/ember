import Foundation

/// Whether Night Shift is warming the display, through the private `CBBlueLightClient`.
final class NightShift {
    private let client: BlueLightClient

    /// Nil if this Mac or version of macOS does not offer it.
    init?() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type
        else { return nil }
        let object = type.init()
        let selectors = [
            #selector(BlueLightClient.getStatus(_:)), #selector(BlueLightClient.setStatusNotificationBlock(_:)),
        ]
        guard selectors.allSatisfy(object.responds(to:)) else { return nil }
        client = unsafeBitCast(object, to: BlueLightClient.self)
    }

    /// True whether its schedule or the user turned it on.
    var isOn: Bool {
        // {BOOL active, enabled, sunSchedulePermitted; int mode; schedule of 4 ints; uint64 flags; BOOL available}
        // is 40 bytes. The rest is spare, in case macOS adds to it.
        withUnsafeTemporaryAllocation(byteCount: 128, alignment: 8) { status in
            status.initializeMemory(as: UInt8.self, repeating: 0)
            return client.getStatus(status.baseAddress!) && status[1] != 0
        }
    }

    func observe(_ handler: @escaping @MainActor () -> Void) {
        // Arrives on a queue of the daemon client's own.
        let block: @Sendable () -> Void = { DispatchQueue.main.async { handler() } }
        client.setStatusNotificationBlock(block)
    }
}

@objc private protocol BlueLightClient {
    @objc(getBlueLightStatus:)
    func getStatus(_ status: UnsafeMutableRawPointer) -> Bool

    @objc(setStatusNotificationBlock:)
    func setStatusNotificationBlock(_ block: @escaping @convention(block) @Sendable () -> Void)
}
