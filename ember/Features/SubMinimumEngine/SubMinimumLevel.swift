import Foundation

/// User-facing slider mapping across regular and hidden keyboard brightness.
enum UserBrightnessRange {
    /// The native minimum is the handoff point between CoreBrightness writes and Ember's engine.
    static let nativeMinimumBrightness = 1.0 / 16.0
    /// A wider UI zone makes the hidden range controllable instead of a tiny sliver of the slider.
    static let subMinimumSliderUpperBound = 0.5
    /// The first maintained strobe tick leaves a distinct hardware-off stop at zero.
    static let subMinimumSliderLowerBound = subMinimumSliderUpperBound / Double(SubMinimumLevel.allCases.count)
    /// Native keyboard brightness changes in sixteenth steps on supported Mac keyboards.
    static let regularStepCount = 16

    /// Visible snap targets across Ember's hidden range and native keyboard brightness.
    static var tickPositions: [Double] {
        let offTick = [KeyboardBrightnessPreset.off.brightnessPosition]
        let subMinimumTicks = SubMinimumLevel.allCases.map {
            sliderPosition(forSubMinimumPosition: $0.position)
        }
        let regularTicks = (1...regularStepCount).map {
            sliderPosition(forRegularBrightness: Double($0) / Double(regularStepCount))
        }
        return Array(Set(offTick + subMinimumTicks + regularTicks)).sorted()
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
        let normalized = (clamped(position) - subMinimumSliderLowerBound)
            / (subMinimumSliderUpperBound - subMinimumSliderLowerBound)
        return min(max(normalized, 0), 1)
    }

    /// Places a measured hidden-range anchor inside the lower slider zone.
    static func sliderPosition(forSubMinimumPosition position: Double) -> Double {
        subMinimumSliderLowerBound
            + (subMinimumSliderUpperBound - subMinimumSliderLowerBound) * clamped(position)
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

/// Named brightness stops exposed in compact UI and automation rules.
enum KeyboardBrightnessPreset: String, CaseIterable, Codable, Identifiable {
    case off
    case minimum
    case night
    case dim
    case standard

    var id: String { rawValue }

    /// Menu labels stay short enough for the menu bar popover.
    var title: String {
        switch self {
        case .off:
            "Off"
        case .minimum:
            "Minimum"
        case .night:
            "Night"
        case .dim:
            "Dim"
        case .standard:
            "Standard"
        }
    }

    /// SF Symbols chosen for brightness progression rather than decorative variety.
    var systemImage: String {
        switch self {
        case .off:
            "power"
        case .minimum:
            "moon.zzz"
        case .night:
            "moon.stars"
        case .dim:
            "sun.min"
        case .standard:
            "sun.max"
        }
    }

    /// Slider target; interior presets divide the hidden range into equal visible thirds.
    var brightnessPosition: Double {
        switch self {
        case .off:
            0
        case .minimum:
            UserBrightnessRange.sliderPosition(forSubMinimumPosition: 0)
        case .night:
            UserBrightnessRange.sliderPosition(forSubMinimumPosition: 1.0 / 3.0)
        case .dim:
            UserBrightnessRange.sliderPosition(forSubMinimumPosition: 2.0 / 3.0)
        case .standard:
            UserBrightnessRange.subMinimumSliderUpperBound
        }
    }

    /// Off is a true hardware-off command, not a maintained sub-minimum strobe.
    var writesHardwareOff: Bool {
        self == .off
    }

    /// Slider-derived labels use exact preset ticks; arbitrary ticks remain custom.
    static func sliderPreset(at position: Double) -> KeyboardBrightnessPreset? {
        Self.allCases
            .first { abs($0.brightnessPosition - position) < 0.000_001 }
    }
}

/// Measured sub-minimum anchors used by tests and profile validation.
/// The first `SubMinimumProfile.gatedAnchorCount` anchors are gated duty-1 levels dimmer than the
/// steady-light floor; the rest are steady servo duties.
enum SubMinimumLevel: Int, CaseIterable, Identifiable {
    case level1, level2, level3, level4, level5
    case level6, level7, level8, level9, level10
    case level11, level12, level13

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
///
/// The hidden domain has two zones. At and above the gated boundary the servo holds a steady PWM
/// duty (1...69). Below it there is no dimmer steady state - duty 1/960 is the register floor - so
/// light is produced temporally: single duty-1 frames gated on a whole-frame cycle via the strobe
/// path, reaching 1/2, 1/3, and 1/4 of the steady floor's output.
struct SubMinimumProfile: Equatable {
    /// Steady PWM duty setpoint; nil in the gated zone, where the strobe path runs even on
    /// servo-capable hardware.
    let servoTargetDuty: Int?
    /// Whole render frames per gated cycle (one of them lit); nil for steady levels.
    let gatedFrames: Int?
    /// Strobe pulse period.
    let cycleIntervalMs: Int
    /// Strobe bright window per pulse.
    let anchorHoldMs: Int
    /// Strobe fade duration; 8 ms avoids measured low-duration flash starts.
    let fadeSpeed: Int32 = 8

    /// Gated periods are microsecond-exact frame multiples: a millisecond-rounded period drifts
    /// ~0.3 ms per cycle against the 60 Hz render clock, sweeping the write phase through the
    /// latch window that produces double-bright (duty 2) first frames every few seconds.
    var pulsePeriodMicroseconds: Int {
        if let gatedFrames {
            return gatedFrames * 1_000_000 / 60
        }
        return timerIntervalMs * 1_000
    }

    /// Gated anchors below steady duty 1: one bright frame in 4, 3, then 2 (15/20/30 Hz).
    static let gatedAnchorCount = 3
    /// Position where the gated zone ends and steady servo duties begin; aligned to level anchors.
    static let gatedZoneUpperBound = Double(gatedAnchorCount) / Double(SubMinimumLevel.allCases.count - 1)
    /// backlightd renders animation frames on a 60 Hz clock; a write lands at the next frame.
    private static let evaluationFrameMs = 1000.0 / 60.0

    /// Measured strobe anchors: (period, bright window).
    private static let strobeAnchors: [(cycleMs: Int, holdMs: Int)] = [
        (66, 2), (61, 2), (57, 2), (52, 2), (47, 2),
        (43, 2), (38, 3), (34, 4), (30, 5), (26, 6),
    ]

    /// Interpolates measured anchors for continuous slider movement; snapping lands on the anchors.
    init(position: Double) {
        let clamped = min(max(position, 0), 1)

        if clamped < Self.gatedZoneUpperBound {
            // Cycles are whole frame multiples so the pulse train cannot beat against backlightd's
            // render clock: gap lengths stay constant instead of wobbling between frame counts.
            // A 2 ms hold means the off write lands within the anchor's frame - exactly one lit
            // frame per cycle, so brightness is 1/frames of steady duty 1.
            let fraction = clamped / Self.gatedZoneUpperBound
            let frames = max(Int((4.0 - 3.0 * fraction).rounded()), 2)
            servoTargetDuty = nil
            gatedFrames = frames
            cycleIntervalMs = Int((Double(frames) * Self.evaluationFrameMs).rounded())
            anchorHoldMs = 2
            return
        }

        let normalized = (clamped - Self.gatedZoneUpperBound) / (1 - Self.gatedZoneUpperBound)
        let anchors = Self.strobeAnchors
        let scaled = normalized * Double(anchors.count - 1)
        let lowerIndex = min(Int(scaled), anchors.count - 1)
        let upperIndex = min(lowerIndex + 1, anchors.count - 1)
        let fraction = scaled - Double(lowerIndex)

        func mix(_ lower: Int, _ upper: Int) -> Int {
            Int((Double(lower) + Double(upper - lower) * fraction).rounded())
        }

        servoTargetDuty = KeyboardBacklightHardware.servoDuty(forPosition: normalized)
        gatedFrames = nil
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
