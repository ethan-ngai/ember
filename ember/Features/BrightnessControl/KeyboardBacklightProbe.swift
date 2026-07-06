import Darwin
import Foundation
import os

/// One-shot hardware inspection for diagnostics.
final class KeyboardBacklightProbe {
    private let log = Logger(subsystem: "Ember", category: "KeyboardBacklightProbe")

    /// Framework presence check, not proof that private keyboard symbols are callable.
    let coreBrightnessAvailable: Bool

    init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) {
            dlclose(handle)
            coreBrightnessAvailable = true
        } else {
            coreBrightnessAvailable = false
        }
    }

    /// IOKit-only diagnostics; no production PWM writes.
    func diagnostics(currentLevel: Double?, isActive: Bool) -> KeyboardBacklightDiagnostics {
        let services = IOKitBacklightService.discover()
        let pwmState = firstPWMState(in: services)
        let enabled = services.compactMap { $0.booleanProperty(containing: ["enabled"]) }.first

        log.info(
            """
            Probe diagnostics CoreBrightness=\(self.coreBrightnessAvailable), \
            IOKit=\(!services.isEmpty), high=\(pwmState?.highPeriod ?? -1), \
            low=\(pwmState?.lowPeriod ?? -1), enabled=\(enabled.map(String.init) ?? "nil")
            """
        )

        return KeyboardBacklightDiagnostics(
            coreBrightnessAvailable: coreBrightnessAvailable,
            iokitKeyboardBacklightAvailable: !services.isEmpty,
            highPeriod: pwmState?.highPeriod,
            lowPeriod: pwmState?.lowPeriod,
            enabled: enabled,
            currentLevel: currentLevel,
            isActive: isActive
        )
    }

    /// Searches several private key spellings.
    private func firstPWMState(in services: [IOKitBacklightService]) -> PWMState? {
        for service in services {
            let high = service.integerProperty(containing: ["high", "period"])
                ?? service.integerProperty(containing: ["high"])
            let low = service.integerProperty(containing: ["low", "period"])
                ?? service.integerProperty(containing: ["low"])

            if let high, let low, high >= 0, low >= 0, high + low > 0 {
                return PWMState(highPeriod: high, lowPeriod: low)
            }
        }

        return nil
    }
}
