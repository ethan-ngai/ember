import Foundation

/// User-facing dimming choices stay qualitative because tiny CoreBrightness values are hardware-dependent in practice.
enum SubMinimumLevel: String, CaseIterable, Codable, Identifiable {
    case minimum
    case ultraLow
    case veryLow
    case low
    case mediumLow
    case nearMinimum
    case level7
    case level8
    case level9
    case level10

    var id: String { rawValue }

    /// Menu labels describe perceived output without promising exact hardware brightness.
    var displayName: String {
        "Level \(presetIndex + 1)"
    }

    /// Defaults seed every fade-cycle knob so calibration starts from values that work on most hardware.
    var defaultProfile: HoldProfile {
        let preset = Self.presets[presetIndex]
        return Self.makeProfile(
            preset: preset
        )
    }

    /// Interpolated defaults let the menu slider move continuously while still anchoring to tested presets.
    static func defaultProfile(for position: Double) -> HoldProfile {
        let clamped = min(max(position, 0), 1)
        let scaledPosition = clamped * Double(presets.count - 1)
        let lowerIndex = min(max(Int(floor(scaledPosition)), 0), presets.count - 1)
        let upperIndex = min(lowerIndex + 1, presets.count - 1)
        let fraction = scaledPosition - Double(lowerIndex)
        let lower = presets[lowerIndex]
        let upper = presets[upperIndex]

        return makeProfile(
            preset: (
                cycleMs: interpolate(lower.cycleMs, upper.cycleMs, fraction: fraction),
                anchorHoldMs: interpolate(lower.anchorHoldMs, upper.anchorHoldMs, fraction: fraction),
                fadeSpeed: Int32(interpolate(Int(lower.fadeSpeed), Int(upper.fadeSpeed), fraction: fraction)),
                fadeDelayBeforeReanchorMs: interpolate(
                    lower.fadeDelayBeforeReanchorMs,
                    upper.fadeDelayBeforeReanchorMs,
                    fraction: fraction
                ),
                jitterMs: interpolate(lower.jitterMs, upper.jitterMs, fraction: fraction)
            )
        )
    }

    /// Shared construction keeps discrete picker anchors and continuous slider output behaviorally identical.
    private static func makeProfile(
        preset: (cycleMs: Int, anchorHoldMs: Int, fadeSpeed: Int32, fadeDelayBeforeReanchorMs: Int, jitterMs: Int)
    ) -> HoldProfile {
        HoldProfile(
            interruptDelayMs: preset.anchorHoldMs,
            correctionIntervalMs: preset.cycleMs,
            anchorBrightness: 1.0 / 16.0,
            fadeSpeed: preset.fadeSpeed,
            timerLeewayMs: 0,
            fadeDelayBeforeReanchorMs: preset.fadeDelayBeforeReanchorMs,
            reanchorStrength: 1.0,
            correctionCount: 0,
            correctionSpacingMs: 12,
            jitterMs: preset.jitterMs,
            dimmingCurve: .linear,
            startupBoostStrength: 1.0,
            startupDurationMs: 0,
            microPulseShape: .flat,
            targetAverageBrightness: 0,
            maxPulseBrightness: 1.0,
            adaptiveRecoveryEnabled: false
        )
    }

    /// Preset index is the stable bridge between user-facing slider position and hardware timing.
    private var presetIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    /// Ten anchors keep picker choices readable while the slider interpolates between them.
    ///
    /// Fade speed is pinned at 8 on every preset: PWM-register captures show backlightd's up-ramp
    /// first step is duty 1/960 at speeds >= 6 but duty 2-69 at speeds <= 5, where each escaped
    /// step renders as a visible flash. At speed 8 the per-pulse light output is constant
    /// (measured energy CV 0.02 vs 3.2 at speed 4), so brightness is set purely by pulse density.
    private static let presets: [
        (cycleMs: Int, anchorHoldMs: Int, fadeSpeed: Int32, fadeDelayBeforeReanchorMs: Int, jitterMs: Int)
    ] = [
        (66, 2, 8, 38, 0),
        (61, 2, 8, 35, 0),
        (57, 2, 8, 32, 0),
        (52, 2, 8, 29, 0),
        (47, 2, 8, 26, 0),
        (43, 2, 8, 23, 0),
        (38, 3, 8, 21, 0),
        (34, 4, 8, 17, 0),
        (30, 5, 8, 13, 0),
        (26, 6, 8, 8, 0),
    ]

    /// Rounded interpolation is deliberate because CoreBrightness timing knobs are millisecond/integer based.
    private static func interpolate(_ lower: Int, _ upper: Int, fraction: Double) -> Int {
        Int((Double(lower) + (Double(upper - lower) * fraction)).rounded())
    }
}

/// Allowed ranges for each fade-cycle knob, exposed so the Preferences sliders share clamping with the engine.
enum HoldProfileRange {
    static let interruptDelayMs: ClosedRange<Int> = 1...20
    static let correctionIntervalMs: ClosedRange<Int> = 24...300
    static let anchorBrightness: ClosedRange<Double> = 0.0...0.25
    static let fadeSpeed: ClosedRange<Int32> = 1...10
    static let timerLeewayMs: ClosedRange<Int> = 0...10
    static let fadeDelayBeforeReanchorMs: ClosedRange<Int> = 0...250
    static let reanchorStrength: ClosedRange<Double> = 0.0...1.0
    static let correctionCount: ClosedRange<Int> = 0...8
    static let correctionSpacingMs: ClosedRange<Int> = 1...80
    static let jitterMs: ClosedRange<Int> = 0...30
    static let startupBoostStrength: ClosedRange<Double> = 1.0...3.0
    static let startupDurationMs: ClosedRange<Int> = 0...5_000
    static let targetAverageBrightness: ClosedRange<Double> = 0.0...0.25
    static let maxPulseBrightness: ClosedRange<Double> = 0.0...1.0
}

/// Curve options reshape user-facing brightness so low-end slider movement maps onto perceptually smaller hardware writes.
enum DimmingCurve: String, Codable, CaseIterable, Identifiable {
    case linear
    case gamma
    case exponential

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .linear:
            "Linear"
        case .gamma:
            "Gamma (perceptual)"
        case .exponential:
            "Exponential"
        }
    }

    /// Map a normalized brightness through the chosen response curve so low-end values land where the eye expects them.
    func map(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        switch self {
        case .linear:
            return clamped
        case .gamma:
            return pow(clamped, 2.2)
        case .exponential:
            return pow(clamped, 3.0)
        }
    }
}

/// Pulse shape distributes amplitude across the cycle's corrections so visible flashes can be smoothed or rhythmically broken.
enum MicroPulseShape: String, Codable, CaseIterable, Identifiable {
    case flat
    case sawtooth
    case triangle
    case multiPulse

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flat:
            "Flat"
        case .sawtooth:
            "Sawtooth (decay)"
        case .triangle:
            "Triangle (peak)"
        case .multiPulse:
            "Multi-pulse (alternating)"
        }
    }

    /// Returns a 0...1 amplitude multiplier for the i-th correction in a cycle of `count` corrections.
    func amplitudeMultiplier(index: Int, count: Int) -> Double {
        guard count > 1 else { return 1.0 }
        let position = Double(index) / Double(count - 1)
        switch self {
        case .flat:
            return 1.0
        case .sawtooth:
            return max(1.0 - position, 0.1)
        case .triangle:
            return 1.0 - abs(2.0 * position - 1.0)
        case .multiPulse:
            return index.isMultiple(of: 2) ? 1.0 : 0.4
        }
    }
}

/// Every fade-cycle parameter is stored so calibration can adjust each one independently per dim level.
struct HoldProfile: Codable, Equatable {
    /// The anchor hold gives hardware a visible starting point before the off animation begins.
    var interruptDelayMs: Int
    /// The cycle interval is the total period; treat this as a stability knob rather than a brightness knob.
    var correctionIntervalMs: Int
    /// The anchor level is the visible "high" each cycle returns to before the next off fade.
    var anchorBrightness: Double
    /// CoreBrightness animation speed must be non-zero to enter the hidden fade path instead of jumping to off.
    var fadeSpeed: Int32
    /// Timer leeway lets the kernel coalesce wakeups; tighter values reduce flicker but cost more CPU.
    var timerLeewayMs: Int
    /// Time the keyboard is allowed to fade before the first mid-cycle re-anchor; the primary brightness knob.
    var fadeDelayBeforeReanchorMs: Int
    /// Fraction of `anchorBrightness` written by mid-cycle corrections; lower values stay dimmer between cycles.
    var reanchorStrength: Double
    /// Number of mid-cycle corrective re-anchors per cycle; 0 disables corrections entirely.
    var correctionCount: Int
    /// Spacing between corrective re-anchors when `correctionCount` is greater than 1.
    var correctionSpacingMs: Int
    /// Optional phase offset is kept for manual tuning, but shipped profiles default to stable cadence.
    var jitterMs: Int
    /// Response curve applied to anchor and correction levels so perceived brightness scales smoothly at the low end.
    var dimmingCurve: DimmingCurve
    /// Multiplier applied to correction strength during the startup window so the backlight reliably engages from off.
    var startupBoostStrength: Double
    /// Duration of the boosted startup window before steady-state pacing takes over.
    var startupDurationMs: Int
    /// Amplitude waveform across mid-cycle corrections so perceived smoothing can be sculpted.
    var microPulseShape: MicroPulseShape
    /// Target perceived average brightness; when positive, replaces the computed correction level for steady-state hold.
    var targetAverageBrightness: Double
    /// Hard cap on any individual correction write so even boost or curve interactions cannot produce a visible flash.
    var maxPulseBrightness: Double
    /// Enables a periodic safety read; if the keyboard has drifted toward off, the engine briefly reasserts anchor.
    var adaptiveRecoveryEnabled: Bool

    /// Decoding tolerates older preference blobs missing the newer knobs by filling them with the level defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SubMinimumLevel.low.defaultProfile

        interruptDelayMs = try container.decodeIfPresent(Int.self, forKey: .interruptDelayMs) ?? fallback.interruptDelayMs
        correctionIntervalMs = try container.decodeIfPresent(Int.self, forKey: .correctionIntervalMs) ?? fallback.correctionIntervalMs
        anchorBrightness = try container.decodeIfPresent(Double.self, forKey: .anchorBrightness) ?? fallback.anchorBrightness
        fadeSpeed = try container.decodeIfPresent(Int32.self, forKey: .fadeSpeed) ?? fallback.fadeSpeed
        timerLeewayMs = try container.decodeIfPresent(Int.self, forKey: .timerLeewayMs) ?? fallback.timerLeewayMs
        fadeDelayBeforeReanchorMs = try container.decodeIfPresent(Int.self, forKey: .fadeDelayBeforeReanchorMs) ?? fallback.fadeDelayBeforeReanchorMs
        reanchorStrength = try container.decodeIfPresent(Double.self, forKey: .reanchorStrength) ?? fallback.reanchorStrength
        correctionCount = try container.decodeIfPresent(Int.self, forKey: .correctionCount) ?? fallback.correctionCount
        correctionSpacingMs = try container.decodeIfPresent(Int.self, forKey: .correctionSpacingMs) ?? fallback.correctionSpacingMs
        jitterMs = try container.decodeIfPresent(Int.self, forKey: .jitterMs) ?? fallback.jitterMs
        dimmingCurve = try container.decodeIfPresent(DimmingCurve.self, forKey: .dimmingCurve) ?? fallback.dimmingCurve
        startupBoostStrength = try container.decodeIfPresent(Double.self, forKey: .startupBoostStrength) ?? fallback.startupBoostStrength
        startupDurationMs = try container.decodeIfPresent(Int.self, forKey: .startupDurationMs) ?? fallback.startupDurationMs
        microPulseShape = try container.decodeIfPresent(MicroPulseShape.self, forKey: .microPulseShape) ?? fallback.microPulseShape
        targetAverageBrightness = try container.decodeIfPresent(Double.self, forKey: .targetAverageBrightness) ?? fallback.targetAverageBrightness
        maxPulseBrightness = try container.decodeIfPresent(Double.self, forKey: .maxPulseBrightness) ?? fallback.maxPulseBrightness
        adaptiveRecoveryEnabled = try container.decodeIfPresent(Bool.self, forKey: .adaptiveRecoveryEnabled) ?? fallback.adaptiveRecoveryEnabled
    }

    /// Explicit construction is the path used by defaults and live calibration mutations.
    init(
        interruptDelayMs: Int,
        correctionIntervalMs: Int,
        anchorBrightness: Double,
        fadeSpeed: Int32,
        timerLeewayMs: Int,
        fadeDelayBeforeReanchorMs: Int,
        reanchorStrength: Double,
        correctionCount: Int,
        correctionSpacingMs: Int,
        jitterMs: Int,
        dimmingCurve: DimmingCurve,
        startupBoostStrength: Double,
        startupDurationMs: Int,
        microPulseShape: MicroPulseShape,
        targetAverageBrightness: Double,
        maxPulseBrightness: Double,
        adaptiveRecoveryEnabled: Bool
    ) {
        self.interruptDelayMs = interruptDelayMs
        self.correctionIntervalMs = correctionIntervalMs
        self.anchorBrightness = anchorBrightness
        self.fadeSpeed = fadeSpeed
        self.timerLeewayMs = timerLeewayMs
        self.fadeDelayBeforeReanchorMs = fadeDelayBeforeReanchorMs
        self.reanchorStrength = reanchorStrength
        self.correctionCount = correctionCount
        self.correctionSpacingMs = correctionSpacingMs
        self.jitterMs = jitterMs
        self.dimmingCurve = dimmingCurve
        self.startupBoostStrength = startupBoostStrength
        self.startupDurationMs = startupDurationMs
        self.microPulseShape = microPulseShape
        self.targetAverageBrightness = targetAverageBrightness
        self.maxPulseBrightness = maxPulseBrightness
        self.adaptiveRecoveryEnabled = adaptiveRecoveryEnabled
    }
}

extension SubMinimumLevel {
    /// CoreBrightness animation speed must be non-zero to enter the hidden fade path instead of jumping to off.
    var coreBrightnessFadeProfile: CoreBrightnessFadeProfile {
        CalibrationProfile.legacyDefault.fadeProfile(for: self)
    }
}

/// A compact profile keeps the hot path allocation-free and makes wakeup frequency explicit.
struct CoreBrightnessFadeProfile: Equatable {
    let anchorBrightness: Double
    let anchorHoldMs: Int
    let cycleIntervalMs: Int
    let fadeSpeed: Int32
    let timerLeewayMs: Int
    let fadeDelayBeforeReanchorMs: Int
    let reanchorStrength: Double
    let correctionCount: Int
    let correctionSpacingMs: Int
    let jitterMs: Int
    let dimmingCurve: DimmingCurve
    let startupBoostStrength: Double
    let startupDurationMs: Int
    let microPulseShape: MicroPulseShape
    let targetAverageBrightness: Double
    let maxPulseBrightness: Double
    let adaptiveRecoveryEnabled: Bool

    /// The repeating interval has to be wide enough to host every scheduled sub-event in a single cycle.
    var timerIntervalMs: Int {
        max(cycleIntervalMs, minimumCyclePeriodMs)
    }

    /// The delayed fade starts after the anchor has had a chance to take effect.
    var anchorHoldIntervalMs: Int {
        max(anchorHoldMs, 1)
    }

    /// Returns the steady-state correction level for a given pulse index, applying shape, target, curve, and pulse cap.
    func correctionLevel(index: Int, boost: Double) -> Double {
        let baseTarget: Double
        if targetAverageBrightness > 0 {
            baseTarget = targetAverageBrightness
        } else {
            baseTarget = anchorBrightness * reanchorStrength
        }

        let shaped = baseTarget * microPulseShape.amplitudeMultiplier(index: index, count: correctionCount)
        let boosted = shaped * max(boost, 1.0)
        let curved = dimmingCurve.map(boosted)
        return min(curved, maxPulseBrightness)
    }

    /// Returns the curve-mapped anchor write value used at the top of every cycle.
    var anchorWriteLevel: Double {
        min(dimmingCurve.map(anchorBrightness), maxPulseBrightness)
    }

    /// Zero corrections collapses to the historical anchor + fade pacing; otherwise reserve space for every correction.
    private var minimumCyclePeriodMs: Int {
        if correctionCount <= 0 {
            return anchorHoldMs + 4
        }
        return anchorHoldMs + fadeDelayBeforeReanchorMs + max(correctionCount - 1, 0) * correctionSpacingMs + 4
    }
}

extension CalibrationProfile {
    /// Saved timing feeds the live fade cycle so tuning survives relaunches and hardware differences.
    func fadeProfile(for level: SubMinimumLevel) -> CoreBrightnessFadeProfile {
        let storedProfile = profile(for: level)
        // Fast cadences can look like ordinary minimum brightness because the off animation never settles.
        let profile = storedProfile.correctionIntervalMs < HoldProfileRange.correctionIntervalMs.lowerBound
            ? level.defaultProfile
            : storedProfile

        return fadeProfile(from: profile)
    }

    /// Continuous slider positions interpolate defaults instead of mutating each saved preset.
    func fadeProfile(forPosition position: Double) -> CoreBrightnessFadeProfile {
        fadeProfile(from: SubMinimumLevel.defaultProfile(for: position))
    }

    /// Shared conversion keeps discrete and continuous profiles clamped through the same engine contract.
    private func fadeProfile(from profile: HoldProfile) -> CoreBrightnessFadeProfile {
        return CoreBrightnessFadeProfile(
            anchorBrightness: clamp(profile.anchorBrightness, to: HoldProfileRange.anchorBrightness),
            anchorHoldMs: clamp(profile.interruptDelayMs, to: HoldProfileRange.interruptDelayMs),
            cycleIntervalMs: clamp(profile.correctionIntervalMs, to: HoldProfileRange.correctionIntervalMs),
            fadeSpeed: clamp(profile.fadeSpeed, to: HoldProfileRange.fadeSpeed),
            timerLeewayMs: clamp(profile.timerLeewayMs, to: HoldProfileRange.timerLeewayMs),
            fadeDelayBeforeReanchorMs: clamp(profile.fadeDelayBeforeReanchorMs, to: HoldProfileRange.fadeDelayBeforeReanchorMs),
            reanchorStrength: clamp(profile.reanchorStrength, to: HoldProfileRange.reanchorStrength),
            correctionCount: clamp(profile.correctionCount, to: HoldProfileRange.correctionCount),
            correctionSpacingMs: clamp(profile.correctionSpacingMs, to: HoldProfileRange.correctionSpacingMs),
            jitterMs: clamp(profile.jitterMs, to: HoldProfileRange.jitterMs),
            dimmingCurve: profile.dimmingCurve,
            startupBoostStrength: clamp(profile.startupBoostStrength, to: HoldProfileRange.startupBoostStrength),
            startupDurationMs: clamp(profile.startupDurationMs, to: HoldProfileRange.startupDurationMs),
            microPulseShape: profile.microPulseShape,
            targetAverageBrightness: clamp(profile.targetAverageBrightness, to: HoldProfileRange.targetAverageBrightness),
            maxPulseBrightness: clamp(profile.maxPulseBrightness, to: HoldProfileRange.maxPulseBrightness),
            adaptiveRecoveryEnabled: profile.adaptiveRecoveryEnabled
        )
    }

    /// Live nudges adjust the off window because that controls the dimmer-versus-smoother tradeoff directly.
    mutating func adjustCycle(for level: SubMinimumLevel, deltaMs: Int) {
        mutate(level: level) { profile in
            profile.correctionIntervalMs = clamp(
                profile.correctionIntervalMs + deltaMs,
                to: HoldProfileRange.correctionIntervalMs
            )
        }
    }

    /// Direct knob writes let the Preferences sliders push any single parameter without touching the others.
    mutating func updateProfile(for level: SubMinimumLevel, _ transform: (inout HoldProfile) -> Void) {
        mutate(level: level, transform: transform)
    }

    private mutating func mutate(level: SubMinimumLevel, transform: (inout HoldProfile) -> Void) {
        switch level {
        case .minimum:
            transform(&minimum)
        case .ultraLow:
            transform(&ultraLow)
        case .veryLow:
            transform(&veryLow)
        case .low:
            transform(&low)
        case .mediumLow:
            transform(&mediumLow)
        case .nearMinimum:
            transform(&nearMinimum)
        case .level7:
            transform(&level7)
        case .level8:
            transform(&level8)
        case .level9:
            transform(&level9)
        case .level10:
            transform(&level10)
        }
        calibratedAt = Date()
    }
}

/// Generic clamp keeps slider write paths and engine read paths in agreement.
private func clamp<T: Comparable>(_ value: T, to range: ClosedRange<T>) -> T {
    min(max(value, range.lowerBound), range.upperBound)
}

/// Persisted calibration is retained only so users upgrading from timing-loop builds keep a readable preference record.
struct CalibrationProfile: Codable, Equatable {
    var minimum: HoldProfile
    var ultraLow: HoldProfile
    var veryLow: HoldProfile
    var low: HoldProfile
    var mediumLow: HoldProfile
    var nearMinimum: HoldProfile
    var level7: HoldProfile
    var level8: HoldProfile
    var level9: HoldProfile
    var level10: HoldProfile
    var calibratedAt: Date?

    /// A stable default lets older preference blobs decode without reintroducing calibration UI.
    static let legacyDefault = CalibrationProfile(
        minimum: SubMinimumLevel.minimum.defaultProfile,
        ultraLow: SubMinimumLevel.ultraLow.defaultProfile,
        veryLow: SubMinimumLevel.veryLow.defaultProfile,
        low: SubMinimumLevel.low.defaultProfile,
        mediumLow: SubMinimumLevel.mediumLow.defaultProfile,
        nearMinimum: SubMinimumLevel.nearMinimum.defaultProfile,
        level7: SubMinimumLevel.level7.defaultProfile,
        level8: SubMinimumLevel.level8.defaultProfile,
        level9: SubMinimumLevel.level9.defaultProfile,
        level10: SubMinimumLevel.level10.defaultProfile,
        calibratedAt: nil
    )

    /// Explicit construction keeps ten-level defaults readable and keeps tests independent of Codable details.
    init(
        minimum: HoldProfile,
        ultraLow: HoldProfile,
        veryLow: HoldProfile,
        low: HoldProfile,
        mediumLow: HoldProfile,
        nearMinimum: HoldProfile,
        level7: HoldProfile,
        level8: HoldProfile,
        level9: HoldProfile,
        level10: HoldProfile,
        calibratedAt: Date?
    ) {
        self.minimum = minimum
        self.ultraLow = ultraLow
        self.veryLow = veryLow
        self.low = low
        self.mediumLow = mediumLow
        self.nearMinimum = nearMinimum
        self.level7 = level7
        self.level8 = level8
        self.level9 = level9
        self.level10 = level10
        self.calibratedAt = calibratedAt
    }

    /// Decoding fills newly added presets so older three-level preference blobs do not reset unrelated settings.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minimum = try container.decodeIfPresent(HoldProfile.self, forKey: .minimum) ?? SubMinimumLevel.minimum.defaultProfile
        ultraLow = try container.decodeIfPresent(HoldProfile.self, forKey: .ultraLow) ?? SubMinimumLevel.ultraLow.defaultProfile
        veryLow = try container.decodeIfPresent(HoldProfile.self, forKey: .veryLow) ?? SubMinimumLevel.veryLow.defaultProfile
        low = try container.decodeIfPresent(HoldProfile.self, forKey: .low) ?? SubMinimumLevel.low.defaultProfile
        mediumLow = try container.decodeIfPresent(HoldProfile.self, forKey: .mediumLow) ?? SubMinimumLevel.mediumLow.defaultProfile
        nearMinimum = try container.decodeIfPresent(HoldProfile.self, forKey: .nearMinimum) ?? SubMinimumLevel.nearMinimum.defaultProfile
        level7 = try container.decodeIfPresent(HoldProfile.self, forKey: .level7) ?? SubMinimumLevel.level7.defaultProfile
        level8 = try container.decodeIfPresent(HoldProfile.self, forKey: .level8) ?? SubMinimumLevel.level8.defaultProfile
        level9 = try container.decodeIfPresent(HoldProfile.self, forKey: .level9) ?? SubMinimumLevel.level9.defaultProfile
        level10 = try container.decodeIfPresent(HoldProfile.self, forKey: .level10) ?? SubMinimumLevel.level10.defaultProfile
        calibratedAt = try container.decodeIfPresent(Date.self, forKey: .calibratedAt)
    }

    /// Level lookup is retained for migration/debug tooling that may inspect old timing profiles.
    func profile(for level: SubMinimumLevel) -> HoldProfile {
        switch level {
        case .minimum:
            minimum
        case .ultraLow:
            ultraLow
        case .veryLow:
            veryLow
        case .low:
            low
        case .mediumLow:
            mediumLow
        case .nearMinimum:
            nearMinimum
        case .level7:
            level7
        case .level8:
            level8
        case .level9:
            level9
        case .level10:
            level10
        }
    }
}
