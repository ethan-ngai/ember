import Foundation
import IOKit

/// A snapshot of the keyboard backlight's hardware drive state.
struct KeyboardDutyReading: Equatable {
    /// PWM high-period ticks; the shipped strobe's intended pulses drive exactly 1 tick.
    let duty: Int
    /// Whether the PWM output is gated on; light is emitted only when enabled.
    let isEnabled: Bool
}

/// Abstraction over the hardware duty read so the engine's flash watchdog is testable without IOKit.
protocol KeyboardDutyProbing {
    func dutyReading() -> KeyboardDutyReading?
}

/// Reads the `kbd-backlight` PWM registers from the IORegistry.
///
/// backlightd's driver republishes `high-period`/`low-period`/`enabled` on every level change, which
/// is the only live view of what the LED is actually doing — the CoreBrightness brightness and
/// backlight reads only report targets. Reads are ordinary registry syscalls (tens of microseconds),
/// cheap enough to poll several times per strobe cycle.
final class KeyboardPWMDutyProbe: KeyboardDutyProbing {
    private let entry: io_registry_entry_t
    private let highKey = "high-period" as CFString
    private let enabledKey = "enabled" as CFString

    /// Fails on hardware without an ARM PWM keyboard-backlight device (e.g. Intel Macs), which
    /// simply disables the watchdog rather than the engine.
    init?() {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleARMPWMDevice"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var found: io_registry_entry_t = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            var nameBuffer = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(service, &nameBuffer)
            if String(cString: nameBuffer) == "kbd-backlight" {
                found = service
                break
            }
            IOObjectRelease(service)
        }

        guard found != 0 else {
            return nil
        }
        entry = found
    }

    deinit {
        IOObjectRelease(entry)
    }

    func dutyReading() -> KeyboardDutyReading? {
        guard let high = IORegistryEntryCreateCFProperty(entry, highKey, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int else {
            return nil
        }
        let enabled = (IORegistryEntryCreateCFProperty(entry, enabledKey, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool) ?? false
        return KeyboardDutyReading(duty: high, isEnabled: enabled)
    }
}
