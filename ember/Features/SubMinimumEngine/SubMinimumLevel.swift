import Foundation

/// User-facing dim levels are named anchors on the continuous 0...1 slider domain.
enum SubMinimumLevel: Int, CaseIterable, Identifiable {
    case level1, level2, level3, level4, level5
    case level6, level7, level8, level9, level10

    var id: Int { rawValue }

    var displayName: String {
        "Level \(rawValue + 1)"
    }

    /// Slider position of this anchor in the 0...1 dim domain.
    var position: Double {
        Double(rawValue) / Double(Self.allCases.count - 1)
    }

    /// Closest named anchor for picker and labels.
    static func nearest(position: Double) -> SubMinimumLevel {
        let clamped = min(max(position, 0), 1)
        let index = Int((clamped * Double(allCases.count - 1)).rounded())
        return allCases[index]
    }
}

/// Hardware constants measured on Apple Silicon keyboard backlights (see Tools/strobeprobe.swift).
enum KeyboardBacklightHardware {
    /// Native minimum brightness (0.0625) PWM high-period ticks.
    static let nativeMinimumDuty = 69

    /// Geometric 0...1 mapping; perceived brightness tracks ratios.
    static func servoDuty(forPosition position: Double) -> Int {
        let clamped = min(max(position, 0), 1)
        let duty = pow(Double(nativeMinimumDuty), clamped).rounded()
        return min(max(Int(duty), 1), nativeMinimumDuty)
    }
}

/// Engine profile for one dim position.
struct SubMinimumProfile: Equatable {
    /// PWM duty setpoint held by the servo on hardware with a readable duty register.
    let servoTargetDuty: Int
    /// Strobe fallback: pulse period.
    let cycleIntervalMs: Int
    /// Strobe fallback: bright window per pulse.
    let anchorHoldMs: Int
    /// Strobe fallback fade duration; 8 ms avoids measured low-duration flash starts.
    let fadeSpeed: Int32 = 8

    /// Measured strobe anchors: (period, bright window).
    private static let strobeAnchors: [(cycleMs: Int, holdMs: Int)] = [
        (66, 2), (61, 2), (57, 2), (52, 2), (47, 2),
        (43, 2), (38, 3), (34, 4), (30, 5), (26, 6),
    ]

    /// Interpolates measured anchors for continuous slider movement.
    init(position: Double) {
        let clamped = min(max(position, 0), 1)
        let anchors = Self.strobeAnchors
        let scaled = clamped * Double(anchors.count - 1)
        let lowerIndex = min(Int(scaled), anchors.count - 1)
        let upperIndex = min(lowerIndex + 1, anchors.count - 1)
        let fraction = scaled - Double(lowerIndex)

        func mix(_ lower: Int, _ upper: Int) -> Int {
            Int((Double(lower) + Double(upper - lower) * fraction).rounded())
        }

        servoTargetDuty = KeyboardBacklightHardware.servoDuty(forPosition: clamped)
        cycleIntervalMs = mix(anchors[lowerIndex].cycleMs, anchors[upperIndex].cycleMs)
        anchorHoldMs = mix(anchors[lowerIndex].holdMs, anchors[upperIndex].holdMs)
    }

    /// Repeating strobe interval.
    var timerIntervalMs: Int {
        max(cycleIntervalMs, anchorHoldMs + 4)
    }

    /// Anchor hold before off fade.
    var anchorHoldIntervalMs: Int {
        max(anchorHoldMs, 1)
    }
}
