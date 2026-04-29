import Foundation
import IOKit
import os

/// Thin wrapper around an IOKit registry entry so probe code can reason about likely keyboard-backlight services safely.
struct IOKitBacklightService {
    let name: String
    let registryClass: String
    let properties: [String: Any]

    private static let candidateClasses = [
        "AppleARMPWMBacklight",
        "AppleARMBacklight",
        "AppleKeyboardBacklight",
        "AppleEmbeddedKeyboardBacklight",
        "AppleHIDKeyboardEventDriver",
        "AppleLMUController",
    ]

    private static let candidateNames = [
        "keyboard-backlight",
        "kbd-backlight",
        "KeyboardBacklight",
        "AppleKeyboardBacklight",
    ]

    private static let log = Logger(subsystem: "Ember", category: "IOKitBacklightService")

    /// Targeted matching avoids recursively reading the whole registry, which is expensive enough to spike CPU at launch.
    static func discover() -> [IOKitBacklightService] {
        var services: [IOKitBacklightService] = []
        var seenRegistryIDs = Set<UInt64>()

        for candidateClass in candidateClasses {
            services.append(
                contentsOf: servicesMatching(IOServiceMatching(candidateClass), seenRegistryIDs: &seenRegistryIDs)
            )
        }

        for candidateName in candidateNames {
            services.append(
                contentsOf: servicesMatching(IOServiceNameMatching(candidateName), seenRegistryIDs: &seenRegistryIDs)
            )
        }

        log.info("Discovered \(services.count) targeted keyboard-backlight IOKit services")
        return services
    }

    /// Matching dictionaries transfer ownership to IOKit, so each lookup builds and consumes its own dictionary.
    private static func servicesMatching(
        _ matching: CFMutableDictionary?,
        seenRegistryIDs: inout Set<UInt64>
    ) -> [IOKitBacklightService] {
        guard let matching else {
            return []
        }

        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)

        guard result == KERN_SUCCESS else {
            log.error("IOKit targeted service matching failed with kern_return_t \(result)")
            return []
        }

        defer {
            IOObjectRelease(iterator)
        }

        var services: [IOKitBacklightService] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer {
                IOObjectRelease(entry)
            }

            guard let service = IOKitBacklightService(entry: entry) else {
                continue
            }

            var registryID: UInt64 = 0
            let idResult = IORegistryEntryGetRegistryEntryID(entry, &registryID)
            guard idResult != KERN_SUCCESS || seenRegistryIDs.insert(registryID).inserted else {
                continue
            }

            services.append(service)
        }

        return services
    }

    /// Creating a value snapshot immediately avoids keeping registry handles alive across UI refreshes.
    private init?(entry: io_registry_entry_t) {
        var rawName = [CChar](repeating: 0, count: 128)
        let nameResult = IORegistryEntryGetName(entry, &rawName)
        let entryName = nameResult == KERN_SUCCESS ? String(cString: rawName) : "Unknown"

        var rawClass = [CChar](repeating: 0, count: 128)
        let classResult = IOObjectGetClass(entry, &rawClass)
        let entryClass = classResult == KERN_SUCCESS ? String(cString: rawClass) : "Unknown"

        var unmanagedProperties: Unmanaged<CFMutableDictionary>?
        let propertiesResult = IORegistryEntryCreateCFProperties(
            entry,
            &unmanagedProperties,
            kCFAllocatorDefault,
            IOOptionBits(0)
        )

        guard propertiesResult == KERN_SUCCESS, let unmanagedProperties else {
            return nil
        }

        let dictionary = unmanagedProperties.takeRetainedValue() as NSDictionary
        var properties: [String: Any] = [:]
        for (key, value) in dictionary {
            properties[String(describing: key)] = value
        }

        self.name = entryName
        self.registryClass = entryClass
        self.properties = properties
    }

    /// Property lookup is case-insensitive and substring-based because observed registry keys vary by macOS release.
    func integerProperty(containing fragments: [String]) -> Int? {
        value(containing: fragments).flatMap(Self.integerValue)
    }

    /// Boolean lookup accepts numeric flags because IOKit often exposes enabled state as 0 or 1.
    func booleanProperty(containing fragments: [String]) -> Bool? {
        guard let value = value(containing: fragments) else {
            return nil
        }

        if let bool = value as? Bool {
            return bool
        }

        return Self.integerValue(value).map { $0 != 0 }
    }

    /// Prefer the most specific matching property rather than binding diagnostics to one private key spelling.
    private func value(containing fragments: [String]) -> Any? {
        let loweredFragments = fragments.map { $0.lowercased() }
        return properties.first { key, _ in
            let loweredKey = key.lowercased()
            return loweredFragments.allSatisfy { loweredKey.contains($0) }
        }?.value
    }

    /// IOKit values can bridge through several Foundation numeric representations depending on the source property type.
    private nonisolated static func integerValue(_ value: Any) -> Int? {
        if let int = value as? Int {
            return int
        }

        if let number = value as? NSNumber {
            return number.intValue
        }

        if let string = value as? String {
            return Int(string)
        }

        if let data = value as? Data {
            return data.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return nil
                }

                switch rawBuffer.count {
                case 1:
                    return Int(baseAddress.load(as: UInt8.self))
                case 2:
                    return Int(baseAddress.load(as: UInt16.self))
                case 4:
                    return Int(baseAddress.load(as: UInt32.self))
                case 8:
                    return Int(baseAddress.load(as: UInt64.self))
                default:
                    return nil
                }
            }
        }

        return nil
    }
}
