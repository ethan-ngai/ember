import Foundation
@testable import ember

/// Behaves like `corebrightnessd` driving the PWM register, on a virtual clock. The rules come from
/// disassembling CoreBrightness and were confirmed with `Tools/backlightprobe`.
final class SimulatedBacklight: KeyboardBacklight {
    static let floorDuty = 54
    /// The floor does not fall on a whole tick.
    static let floorLevel = 54.25
    private static let frame = 1.0 / 60

    /// Delay before the daemon acts on a write.
    private static let latency = 0.002
    /// Set while the display sleeps or the lid is closed: output off, writes remembered but not shown.
    var isBlanked = false {
        didSet { if isBlanked != oldValue { ramp(to: isBlanked ? 0 : Self.level(for: requested), milliseconds: 0) } }
    }

    private(set) var now: TimeInterval = 100
    private(set) var writes = 0
    private var requested: Double
    /// Set directly, and when. Lasts until the daemon's next write.
    private var direct: (duty: Int, time: TimeInterval)?
    private var fade: (origin: Double, destination: Double, duration: Double, start: TimeInterval)

    init(brightness: Double) {
        requested = brightness
        let level = Self.level(for: brightness)
        fade = (level, level, 0, 0)
    }

    func advance(to time: TimeInterval) { now = max(now, time) }

    let canSetDuty = true

    func setDuty(_ duty: Int) {
        writes += 1
        direct = (duty, now)
    }

    var duty: Int? {
        if let direct, direct.time >= lastDaemonWrite { return direct.duty }
        let level = level(at: now)
        return level < 0.5 ? 0 : Int(level.rounded())
    }

    var brightness: Double? { isBlanked ? 0 : requested }

    func fade(to brightness: Double, milliseconds: Int, commit: Bool) {
        writes += 1
        let isRepeat = Float(brightness) == Float(requested)
        requested = brightness
        // A blanked backlight always resolves to "off", so there every write is a repeat.
        guard !isRepeat, !isBlanked else { return }
        ramp(to: Self.level(for: brightness), milliseconds: milliseconds & 0xFFFF)
    }

    func setIdleDimmingSuspended(_ suspended: Bool) {}

    /// The rig asks the holder directly instead.
    func observeBrightness(_ handler: (@Sendable (Double) -> Void)?) {}

    private func ramp(to destination: Double, milliseconds: Int) {
        let start = now + Self.latency
        var origin = level(at: start)
        if destination > 0 { origin = max(origin, 0.5) }
        fade = (origin, destination, Double(milliseconds) / 1000, start)
    }

    /// The daemon writes with every step of a fade, and is silent after the last one.
    private var lastDaemonWrite: TimeInterval {
        guard now >= fade.start else { return 0 }
        let steps = min((now - fade.start) / Self.frame, (fade.duration / Self.frame).rounded(.up))
        return fade.start + steps.rounded(.down) * Self.frame
    }

    private func level(at time: TimeInterval) -> Double {
        guard time >= fade.start else { return fade.origin }
        let elapsed = ((time - fade.start) / Self.frame).rounded(.down) * Self.frame
        guard elapsed < fade.duration else { return fade.destination }
        return fade.origin + (fade.destination - fade.origin) * elapsed / fade.duration
    }

    private static func level(for brightness: Double) -> Double {
        brightness == 0 ? 0 : max(brightness * 960, floorLevel)
    }
}
