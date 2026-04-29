import Foundation

/// Capability marker lets the engine choose direct PWM only after read-back verification proves writes are safe.
protocol PWMKeyboardBrightnessBackend: KeyboardBrightnessBackend {
    func getPWMState() throws -> PWMState
    func setPWMState(_ state: PWMState) throws
}

/// Read-first backend stub exposes detected PWM state while keeping production writes disabled until the safe-write milestone.
final class IOKitPWMBackend: PWMKeyboardBrightnessBackend {
    private let probe: KeyboardBacklightProbe

    /// Sharing the probe keeps service matching behavior identical between diagnostics and backend selection.
    init(probe: KeyboardBacklightProbe = KeyboardBacklightProbe()) {
        self.probe = probe
    }

    /// PWM state reads are the only enabled behavior in the diagnostics-parity milestone.
    func getPWMState() throws -> PWMState {
        guard let state = probe.firstPWMState() else {
            throw KeyboardBrightnessError.unavailable("IOKit keyboard-backlight PWM state was not found.")
        }

        return state
    }

    /// Production PWM writes stay disabled until test writes can verify read-back and restore the previous state.
    func setPWMState(_ state: PWMState) throws {
        _ = state
        throw KeyboardBrightnessError.unavailable("IOKit PWM writes are disabled until restore-safe verification is implemented.")
    }

    /// Brightness reads are approximated from PWM duty cycle because IOKit exposes timing periods rather than percentages.
    func getBrightness() throws -> Double {
        try getPWMState().dutyCycle
    }

    /// Absolute brightness writes are intentionally blocked in the first PWM milestone.
    func setBrightness(_ value: Double) throws {
        _ = value
        throw KeyboardBrightnessError.unavailable("IOKit PWM brightness writes are disabled until safe write testing is implemented.")
    }

    /// Stepping is not native to the PWM backend; callers should fall back to CoreBrightness or synthetic keys.
    func stepUp() throws {
        throw KeyboardBrightnessError.unavailable("IOKit PWM backend does not support step-up events.")
    }

    /// Stepping is not native to the PWM backend; callers should fall back to CoreBrightness or synthetic keys.
    func stepDown() throws {
        throw KeyboardBrightnessError.unavailable("IOKit PWM backend does not support step-down events.")
    }

    /// Turning off requires PWM writes, so it remains disabled until restore-safe write testing lands.
    func turnOff() throws {
        throw KeyboardBrightnessError.unavailable("IOKit PWM off writes are disabled until safe write testing is implemented.")
    }
}
