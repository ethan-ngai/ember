import Darwin
import Foundation

/// Placeholder for private CoreBrightness integration so the app prefers direct control when a safe symbol map is added.
final class CoreBrightnessBackend: KeyboardBrightnessBackend {
    private let frameworkHandle: UnsafeMutableRawPointer?

    /// Loading lazily lets the app run on systems where the private framework is absent or moved.
    init() {
        frameworkHandle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
    }

    deinit {
        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
    }

    /// Direct reads are intentionally disabled until the private selector surface is verified on target hardware.
    func getBrightness() throws -> Double {
        throw unavailable()
    }

    /// Direct writes are intentionally disabled until the private selector surface is verified on target hardware.
    func setBrightness(_ value: Double) throws {
        _ = value
        throw unavailable()
    }

    /// Direct stepping is intentionally disabled until CoreBrightness symbols are mapped for keyboard backlight devices.
    func stepUp() throws {
        throw unavailable()
    }

    /// Direct stepping is intentionally disabled until CoreBrightness symbols are mapped for keyboard backlight devices.
    func stepDown() throws {
        throw unavailable()
    }

    /// Direct off control is intentionally disabled until it can be distinguished from display brightness paths.
    func turnOff() throws {
        throw unavailable()
    }

    /// A framework handle alone is not enough to safely call private APIs, so this reports the integration state clearly.
    private func unavailable() -> KeyboardBrightnessError {
        if frameworkHandle == nil {
            return .unavailable("CoreBrightness.framework is not available on this system.")
        }

        return .unavailable("CoreBrightness loaded, but keyboard backlight symbols are not mapped yet.")
    }
}
