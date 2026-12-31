import CoreGraphics
import Foundation

extension LightSource {
    /// How much light there is now, 0...1. Nil if it cannot be told, such as while the lid is closed.
    func read() -> Double? {
        switch self {
        case .room: RoomLight.lux().map(RoomLight.amount)
        case .screen: ScreenBrightness.current()
        }
    }
}

/// The ambient light sensor next to the camera, as `corebrightnessd` smooths it. Needs no permission.
enum RoomLight {
    private static let client: LightPropertyClient? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("BrightnessSystemClient") as? NSObject.Type
        else { return nil }
        let object = type.init()
        guard object.responds(to: #selector(LightPropertyClient.copyProperty(_:))) else { return nil }
        return unsafeBitCast(object, to: LightPropertyClient.self)
    }()

    /// About 0.1 in a dark room, 10 by a lamp and hundreds in daylight.
    static func lux() -> Double? {
        (client?.copyProperty("AggregatedLux") as? NSNumber)?.doubleValue
    }

    /// Eyes judge ratios, so equal steps are equal ratios of light, up to a room in daylight. The stops of a
    /// `LightCurve` are at about 0, 3, 16, 70 and 300 lux.
    nonisolated static func amount(forLux lux: Double) -> Double {
        min(log10(1 + max(lux, 0)) / log10(1 + 300), 1)
    }
}

/// The built-in display's brightness, whoever set it: the user, or macOS adjusting it to the room.
enum ScreenBrightness {
    private typealias Getter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private static let getter: Getter? = {
        guard let library = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY
        ), let symbol = dlsym(library, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: Getter.self)
    }()

    static func current() -> Double? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetOnlineDisplayList(16, &displays, &count)
        var brightness: Float = 0
        guard let getter, let display = displays.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              getter(display, &brightness) == 0
        else { return nil }
        return Double(min(max(brightness, 0), 1))
    }
}

@objc private protocol LightPropertyClient {
    @objc(copyPropertyForKey:)
    func copyProperty(_ key: NSString) -> AnyObject?
}
