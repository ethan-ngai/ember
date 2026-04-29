import Darwin
import Foundation
import os

/// Probe centralizes one-shot hardware inspection so UI diagnostics and backend selection read the same facts.
final class KeyboardBacklightProbe {
    private let log = Logger(subsystem: "Ember", category: "KeyboardBacklightProbe")

    /// CoreBrightness availability is a framework-presence check, not proof that private keyboard symbols are callable.
    var coreBrightnessAvailable: Bool {
        let handle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let handle else {
            return false
        }

        dlclose(handle)
        return true
    }

    /// Diagnostics intentionally read only; PWM writeability is a separate safety milestone.
    func diagnostics(activeBackend: String, currentLevel: Double?, isActive: Bool) -> KeyboardBacklightDiagnostics {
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
            activeBackend: activeBackend,
            currentLevel: currentLevel,
            isActive: isActive
        )
    }

    /// The first coherent high/low pair is enough for diagnostics while later backend work can score services for writes.
    func firstPWMState() -> PWMState? {
        firstPWMState(in: IOKitBacklightService.discover())
    }

    /// Matching several key spellings keeps the probe useful before the exact target registry path is finalized.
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
