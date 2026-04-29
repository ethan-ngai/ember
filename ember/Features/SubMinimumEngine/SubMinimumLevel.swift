import Foundation

/// User-facing dimming choices stay qualitative because the engine is exploiting timing rather than a stable hardware percentage.
enum SubMinimumLevel: String, CaseIterable, Codable, Identifiable {
    case veryLow
    case low
    case mediumLow

    var id: String { rawValue }

    /// Menu labels describe the perceived output without promising exact PWM values.
    var displayName: String {
        switch self {
        case .veryLow:
            "Very Low"
        case .low:
            "Low"
        case .mediumLow:
            "Medium Low"
        }
    }

    /// Defaults use low-duty pulses because synthetic keys can only touch off and the native minimum directly.
    var defaultProfile: HoldProfile {
        switch self {
        case .veryLow:
            HoldProfile(interruptDelayMs: 5, correctionIntervalMs: 28)
        case .low:
            HoldProfile(interruptDelayMs: 7, correctionIntervalMs: 22)
        case .mediumLow:
            HoldProfile(interruptDelayMs: 9, correctionIntervalMs: 16)
        }
    }
}

/// Timing parameters are separated from levels so calibration can tune perceived brightness without changing UI semantics.
struct HoldProfile: Codable, Equatable {
    /// How long the keyboard is allowed to sit at native minimum before being sent back toward off.
    let interruptDelayMs: Int
    /// How long the keyboard remains in the fade/off side of the cycle before the next visible pulse.
    let correctionIntervalMs: Int
}

/// Persisted calibration keeps per-level timing local to the machine because keyboard fade behavior varies by hardware.
struct CalibrationProfile: Codable, Equatable {
    var veryLow: HoldProfile
    var low: HoldProfile
    var mediumLow: HoldProfile
    var calibratedAt: Date?

    /// A stable default lets the hold loop run even before the user performs the noisy calibration process.
    static let fallback = CalibrationProfile(
        veryLow: SubMinimumLevel.veryLow.defaultProfile,
        low: SubMinimumLevel.low.defaultProfile,
        mediumLow: SubMinimumLevel.mediumLow.defaultProfile,
        calibratedAt: nil
    )

    /// Level lookup is centralized so UI and engine code cannot drift on profile mapping.
    func profile(for level: SubMinimumLevel) -> HoldProfile {
        switch level {
        case .veryLow:
            veryLow
        case .low:
            low
        case .mediumLow:
            mediumLow
        }
    }
}
