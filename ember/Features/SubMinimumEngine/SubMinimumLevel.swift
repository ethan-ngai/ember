import Foundation

/// User-facing dimming choices stay qualitative because tiny CoreBrightness values are hardware-dependent in practice.
enum SubMinimumLevel: String, CaseIterable, Codable, Identifiable {
    case veryLow
    case low
    case mediumLow

    var id: String { rawValue }

    /// Menu labels describe perceived output without promising exact hardware brightness.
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

    /// Legacy defaults now seed the CoreBrightness fade cadence used for each perceived level.
    var defaultProfile: HoldProfile {
        switch self {
        case .veryLow:
            HoldProfile(interruptDelayMs: 1, correctionIntervalMs: 16)
        case .low:
            HoldProfile(interruptDelayMs: 2, correctionIntervalMs: 14)
        case .mediumLow:
            HoldProfile(interruptDelayMs: 3, correctionIntervalMs: 12)
        }
    }
}

/// Timing parameters describe a low-wakeup CoreBrightness fade cycle rather than synthetic key pacing.
struct HoldProfile: Codable, Equatable {
    /// The anchor hold gives hardware a visible starting point before the off animation begins.
    let interruptDelayMs: Int
    /// The cycle interval controls perceived brightness while keeping timer wakeups sparse and coalescible.
    let correctionIntervalMs: Int

}

extension SubMinimumLevel {
    /// CoreBrightness animation speed must be non-zero to enter the hidden fade path instead of jumping to off.
    var coreBrightnessFadeProfile: CoreBrightnessFadeProfile {
        CoreBrightnessFadeProfile(
            anchorBrightness: 1.0 / 16.0,
            anchorHoldMs: defaultProfile.interruptDelayMs,
            cycleIntervalMs: defaultProfile.correctionIntervalMs,
            fadeSpeed: 1
        )
    }
}

/// A compact profile keeps the hot path allocation-free and makes wakeup frequency explicit.
struct CoreBrightnessFadeProfile: Equatable {
    let anchorBrightness: Double
    let anchorHoldMs: Int
    let cycleIntervalMs: Int
    let fadeSpeed: Int32

    /// Tight leeway matters here because timer jitter shows up directly as brightness flicker.
    var timerLeewayMs: Int {
        1
    }

    /// The repeating interval stays fast enough to exceed visible flicker while still bounding wakeups.
    var timerIntervalMs: Int {
        max(anchorHoldMs + 4, cycleIntervalMs)
    }

    /// The delayed fade starts after the anchor has had a chance to take effect.
    var anchorHoldIntervalMs: Int {
        max(anchorHoldMs, 1)
    }
}

/// Persisted calibration is retained only so users upgrading from timing-loop builds keep a readable preference record.
struct CalibrationProfile: Codable, Equatable {
    var veryLow: HoldProfile
    var low: HoldProfile
    var mediumLow: HoldProfile
    var calibratedAt: Date?

    /// A stable default lets older preference blobs decode without reintroducing calibration UI.
    static let legacyDefault = CalibrationProfile(
        veryLow: SubMinimumLevel.veryLow.defaultProfile,
        low: SubMinimumLevel.low.defaultProfile,
        mediumLow: SubMinimumLevel.mediumLow.defaultProfile,
        calibratedAt: nil
    )

    /// Level lookup is retained for migration/debug tooling that may inspect old timing profiles.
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
