import Foundation

/// Raw IORegistry PWM timing counts.
struct PWMState: Equatable {
    let highPeriod: Int
    let lowPeriod: Int
}
