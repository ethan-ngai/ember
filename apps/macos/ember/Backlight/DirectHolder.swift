import Foundation

/// Writes the wanted duty into the PWM device itself, where it stays until the daemon next writes.
///
/// The daemon only writes while it fades, so this parks it on the macOS floor first. From there it can
/// also take over again without a jump. While parked, a duty of 0 can only mean that the daemon blanked the
/// keys, for a closed lid for example. Those are left alone until it lights them again.
nonisolated struct DirectHolder: LevelHolder {
    private static let frame = 1.0 / 60
    /// Eyes judge ratios, so a glide changes the duty by the same factor in every frame: half in five.
    private static let glideFactor = pow(2, 1.0 / 5)
    /// How often to look for a duty the daemon changed without reporting a new brightness.
    private static let checkInterval: TimeInterval = 1
    private static let longestHandOver = 10

    private let backlight: KeyboardBacklight
    private let floorDuty: Int
    private(set) var target: Int
    /// Where a glide has got to, between two ticks.
    private var position: Double
    /// The duty last written; nil while the daemon drives the LEDs.
    private var written: Int?
    private var nextStep: TimeInterval = 0
    /// The end of the daemon's fade to the floor, which would overwrite anything written before.
    private var parkedAt: TimeInterval = 0
    /// Until then, a foreign brightness is the daemon settling rather than a user's choice.
    private var settledAt: TimeInterval = 0

    init(backlight: KeyboardBacklight, floorDuty: Int, target: Int, now: TimeInterval) {
        self.backlight = backlight
        self.floorDuty = floorDuty
        self.target = target
        position = Double(min(max(backlight.duty ?? 0, 1), floorDuty))
        park(now: now)
    }

    mutating func retarget(_ newTarget: Int, now: TimeInterval) {
        target = newTarget
    }

    mutating func tick(now: TimeInterval) -> HoldOutcome {
        let duty = backlight.duty ?? 0
        if duty != written {
            written = nil
            if duty == 0 { position = 1 }
            guard now >= parkedAt, duty == floorDuty else { return awaitFloor(duty: duty, now: now) }
        }
        if now >= nextStep { step(now: now) }
        return .wake(at: position == Double(target) ? now + Self.checkInterval : nextStep)
    }

    func overridingBrightness(now: TimeInterval) -> Double? {
        guard now >= settledAt, let brightness = backlight.brightness, MacOSFloor.isForeign(brightness)
        else { return nil }
        return brightness
    }

    func handOver(to brightness: Double, milliseconds: Int, commit: Bool) {
        guard let written, written == backlight.duty else {
            return backlight.fade(to: brightness, milliseconds: milliseconds, commit: commit)
        }
        // The daemon starts at the floor, so going up the keys have to get there first. Going down they have
        // to be done, or its fade would light them up.
        let end = brightness > 0 ? Double(floorDuty) : 1
        let steps = min(Int(abs(log(end / position) / log(Self.glideFactor)).rounded(.up)), Self.longestHandOver)
        for step in 0..<steps {
            backlight.setDuty(Int((position * pow(end / position, Double(step + 1) / Double(steps))).rounded()))
            usleep(UInt32(Self.frame * 1e6))
        }
        backlight.fade(to: brightness, milliseconds: brightness > 0 ? milliseconds : 0, commit: commit)
    }

    private mutating func park(now: TimeInterval) {
        let isBright = (backlight.duty ?? 0) > floorDuty
        // The daemon would ignore the one it has already.
        let current = backlight.brightness ?? 0
        let floor = MacOSFloor.brightnesses.first { abs($0 - current) > 0.0001 } ?? 0
        backlight.fade(to: floor, milliseconds: isBright ? 100 : 0, commit: false)
        parkedAt = isBright ? now + 0.1 + 2 * Self.frame : now
        settledAt = now + 0.5
    }

    private mutating func awaitFloor(duty: Int, now: TimeInterval) -> HoldOutcome {
        // Waiting closely keeps the floor from being seen when the keys light up from dark.
        guard now >= settledAt else { return .wake(at: max(now + 0.001, parkedAt)) }
        if let brightness = overridingBrightness(now: now) { return .overridden(brightness: brightness) }
        guard duty != 0 else { return .wake(at: now + Self.checkInterval) }
        park(now: now)
        return .wake(at: parkedAt)
    }

    private mutating func step(now: TimeInterval) {
        let goal = Double(target)
        position = goal > position ? min(position * Self.glideFactor, goal) : max(position / Self.glideFactor, goal)
        let duty = Int(position.rounded())
        if duty != written { backlight.setDuty(duty) }
        written = duty
        nextStep = now + Self.frame
    }
}
