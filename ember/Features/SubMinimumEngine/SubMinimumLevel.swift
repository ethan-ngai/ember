import Foundation

/// User-facing slider mapping across regular and hidden keyboard brightness.
enum UserBrightnessRange {
    /// The native minimum is the handoff point between CoreBrightness writes and Ember's engine.
    static let nativeMinimumBrightness = 1.0 / 16.0
    /// A wider UI zone makes the hidden range controllable instead of a tiny sliver of the slider.
    static let subMinimumSliderUpperBound = 0.5
    /// Native keyboard brightness changes in sixteenth steps on supported Mac keyboards.
    static let regularStepCount = 16

    /// Visible snap targets across Ember's hidden range and native keyboard brightness.
    static var tickPositions: [Double] {
        let subMinimumTicks = SubMinimumLevel.allCases.map {
            sliderPosition(forSubMinimumPosition: $0.position)
        }
        let regularTicks = (1...regularStepCount).map {
            sliderPosition(forRegularBrightness: Double($0) / Double(regularStepCount))
        }
        return Array(Set(subMinimumTicks + regularTicks)).sorted()
    }

    /// First snapped stop below native minimum; this is where Ember's hidden range begins.
    static var firstSubMinimumTickPosition: Double {
        tickPositions.last { $0 < subMinimumSliderUpperBound } ?? 0
    }

    /// Indicates whether a slider position needs Ember's sub-minimum engine.
    static func isSubMinimum(_ position: Double) -> Bool {
        clamped(position) < subMinimumSliderUpperBound
    }

    /// Converts the lower slider zone into the engine's measured 0...1 hidden-brightness domain.
    static func subMinimumPosition(forSliderPosition position: Double) -> Double {
        min(max(clamped(position) / subMinimumSliderUpperBound, 0), 1)
    }

    /// Places a measured hidden-range anchor inside the lower slider zone.
    static func sliderPosition(forSubMinimumPosition position: Double) -> Double {
        subMinimumSliderUpperBound * clamped(position)
    }

    /// Converts the upper slider zone into normal CoreBrightness keyboard levels.
    static func regularBrightness(forSliderPosition position: Double) -> Double {
        let normalized = (clamped(position) - subMinimumSliderUpperBound) / (1 - subMinimumSliderUpperBound)
        let regularPosition = min(max(normalized, 0), 1)
        return nativeMinimumBrightness + regularPosition * (1 - nativeMinimumBrightness)
    }

    /// Places existing hardware brightness into the regular half of the unified slider.
    static func sliderPosition(forRegularBrightness brightness: Double) -> Double {
        let normalized = (min(max(brightness, nativeMinimumBrightness), 1) - nativeMinimumBrightness)
            / (1 - nativeMinimumBrightness)
        return subMinimumSliderUpperBound + normalized * (1 - subMinimumSliderUpperBound)
    }

    /// Quantizes dragging to the same visible ticks used by the menu and settings UI.
    static func snappedSliderPosition(_ position: Double) -> Double {
        let clampedPosition = clamped(position)
        return tickPositions.min { lhs, rhs in
            abs(lhs - clampedPosition) < abs(rhs - clampedPosition)
        } ?? clampedPosition
    }

    /// Moves through visible stops so shortcuts match the user's slider mental model.
    static func sliderPosition(
        afterStepping position: Double,
        action: KeyboardBrightnessShortcutAction
    ) -> Double {
        let current = snappedSliderPosition(position)

        switch action {
        case .decrease:
            return tickPositions.last { $0 < current } ?? current
        case .increase:
            return tickPositions.first { $0 > current } ?? current
        }
    }

    /// Keeps persisted values and active UI bindings inside the supported slider domain.
    static func clamped(_ position: Double) -> Double {
        min(max(position, 0), 1)
    }
}

/// Measured sub-minimum anchors used by tests and profile validation.
enum SubMinimumLevel: Int, CaseIterable, Identifiable {
    case level1, level2, level3, level4, level5
    case level6, level7, level8, level9, level10

    var id: Int { rawValue }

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
