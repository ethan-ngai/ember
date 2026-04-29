import Foundation

/// PWM state is stored as raw periods because the keyboard controller exposes timing counts, not a stable percentage API.
struct PWMState: Equatable {
    let highPeriod: Int
    let lowPeriod: Int

    /// Zero-total states are treated as invalid by callers because duty cycle would be meaningless.
    var totalPeriod: Int {
        highPeriod + lowPeriod
    }

    /// Duty cycle is useful for diagnostics, but writes should preserve the detected total period whenever possible.
    var dutyCycle: Double {
        guard totalPeriod > 0 else {
            return 0
        }

        return Double(highPeriod) / Double(totalPeriod)
    }
}
