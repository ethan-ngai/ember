import Foundation
import IOKit

/// Keyboard backlight hardware drive snapshot.
struct KeyboardDutyReading: Equatable {
    /// PWM high-period ticks out of the 960-tick period.
    let duty: Int
    /// PWM output gate.
    let isEnabled: Bool
}

/// Hardware duty reader abstraction for servo tests.
protocol KeyboardDutyProbing {
    func dutyReading() -> KeyboardDutyReading?
}

/// Reads the `kbd-backlight` PWM registers from the IORegistry.
///
/// `high-period`/`low-period`/`enabled` are the only live LED-drive signal; CoreBrightness reports targets.
final class KeyboardPWMDutyProbe: KeyboardDutyProbing {
    private let entry: io_registry_entry_t
    private let highKey = "high-period" as CFString
    private let enabledKey = "enabled" as CFString

    /// Fails on hardware without an ARM PWM keyboard-backlight device.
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
