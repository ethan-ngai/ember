import Foundation

/// Holds a duty through the daemon's own fades, for Macs whose PWM device does not take writes from Ember.
///
/// macOS only accepts "off" or a brightness at or above its floor, but fading between the two sweeps
/// through every duty in between. Three properties of `corebrightnessd` make it possible to stop there:
///
/// - A fade is evaluated on a 60 Hz timer that starts with the write, so its position is predictable.
/// - A new write starts from wherever the last fade had got to, with sub-tick precision.
/// - The LEDs only see that position rounded to a whole PWM tick.
///
/// So this fades to the middle of the wanted tick, then keeps reversing the slowest possible fade before
/// it reaches the tick's edge. The daemon is always fading; the LED duty never changes.
nonisolated struct DutyHolder: LevelHolder {
    private enum Direction { case up, down }

    private struct Fade {
        let direction: Direction
        let origin: Double
        let destination: Double
        let milliseconds: Int
        let start: TimeInterval

        /// Ticks moved per evaluation, unsigned.
        var speed: Double {
            abs(destination - origin) / Double(milliseconds) * DutyHolder.frame * 1000
        }

        func position(at now: TimeInterval) -> Double {
            let frames = max((now - start) / DutyHolder.frame, 0).rounded(.down)
            let progress = min(frames * DutyHolder.frame * 1000 / Double(milliseconds), 1)
            return origin + (destination - origin) * progress
        }
    }

    private static let frame = 1.0 / 60
    /// Milliseconds.
    private static let slowestFade = longestFade
    /// Part of the tick a hold leaves unused, split between its two edges.
    private static let margin = 0.6
    /// Fewest frames between writes, so the daemon never coalesces two of them.
    private static let minimumFrames = 3.0
    /// Frames for each halving or doubling of the duty in a large change of level.
    private static let octaveFrames = 5.0
    private static let longestMove = 12.0
    private static let firstBackoff: TimeInterval = 0.25
    private static let maximumBackoff: TimeInterval = 4

    private let backlight: KeyboardBacklight
    private let floorDuty: Double
    private(set) var target: Int
    private var fade: Fade?
    private var writtenBrightness: Double?
    private var position: Double
    private var nextStep: TimeInterval
    private var failures = 0
    /// Until then, a foreign brightness is the daemon settling rather than a user's choice.
    private var settledAt: TimeInterval

    /// - Parameter floorDuty: from `MacOSFloor.measureDuty`. An error here offsets every hold by as much.
    init(backlight: KeyboardBacklight, floorDuty: Double, target: Int, now: TimeInterval) {
        self.backlight = backlight
        self.floorDuty = floorDuty
        self.target = target
        let duty = Double(backlight.duty ?? 0)
        position = abs(duty - floorDuty) <= 0.5 ? floorDuty : duty
        nextStep = now
        settledAt = now + 0.5
    }

    mutating func retarget(_ newTarget: Int, now: TimeInterval) {
        guard newTarget != target else { return }
        target = newTarget
        // On the way down to the floor from a normal level, let it arrive: restarting that fade for every new
        // target of a glide would keep it from ever getting there.
        guard let fade, fade.origin <= floorDuty else { return }

        let distance = Double(target) - fade.position(at: now)
        let direction: Direction = distance > 0 ? .up : .down
        let earliest = max(now, fade.start + Self.minimumFrames * Self.frame)
        if fade.direction == direction, abs(distance) / fade.speed <= Self.longestMove {
            // Heading there fast enough: let the fade run on instead of stuttering through a new one.
            let frames = ((Double(target) - fade.origin).magnitude / fade.speed).rounded()
            nextStep = max(earliest, fade.start + (frames + 0.5) * Self.frame)
        } else {
            nextStep = earliest
        }
    }

    mutating func tick(now: TimeInterval) -> HoldOutcome {
        let isStepping = now >= nextStep
        // Mid-move the register trails the model by a frame, so only judge it once the move has landed.
        if let fade, isStepping || fade.milliseconds == Self.slowestFade {
            position = fade.position(at: now)
            if let duty = backlight.duty {
                let error = abs(Double(duty) - position)
                if error > max(2, 3 * fade.speed) {
                    if let outcome = recover(duty: duty, now: now) { return outcome }
                } else {
                    failures = 0
                    position = min(max(position, Double(duty) - 0.5), Double(duty) + 0.5)
                }
            }
        }

        if now >= nextStep { step(now: now) }
        return .wake(at: nextStep)
    }

    func overridingBrightness(now: TimeInterval) -> Double? {
        // Around a wake-up the daemon may apply its own ambient level, which the holder takes back.
        guard failures == 0, now >= settledAt, let brightness = backlight.brightness,
              MacOSFloor.isForeign(brightness)
        else { return nil }
        return brightness
    }

    func handOver(to brightness: Double, milliseconds: Int, commit: Bool) {
        backlight.fadeAnew(to: brightness, milliseconds: milliseconds, commit: commit)
    }

    // MARK: - Writes

    private mutating func step(now: TimeInterval) {
        let distance = Double(target) - position

        if position > floorDuty {
            // Coming from a normal level: the floor is a position known exactly, unlike the current one.
            start(.up, milliseconds: 100, now: now)
            land(afterFrames: 7)
        } else if abs(distance) <= 0.5 {
            let direction: Direction = fade?.direction == .up ? .down : .up
            // The two directions differ in speed by up to 50 times. Give each a share of the margin to
            // match, so a late timer is equally harmless either way: over half a second.
            let upShare = (floorDuty - Double(target)) / floorDuty
            let upperMargin = min(max(Self.margin * upShare, 0.2), Self.margin - 0.2)
            let edge = Double(target) + (direction == .up ? 0.5 - upperMargin : Self.margin - upperMargin - 0.5)
            let remaining = direction == .up ? edge - position : position - edge
            start(direction, milliseconds: Self.slowestFade, now: now)
            land(afterFrames: remaining / (fade?.speed ?? 1))
        } else if distance < 0, fade?.direction == .down {
            // Off is the only downward target, and the daemon drops repeats; put an upward write between.
            start(.up, milliseconds: Self.slowestFade, now: now)
            nextStep = now + 1.5 * Self.frame
        } else {
            // Eyes judge ratios, so a large change halves or doubles the duty in equal times. A single
            // linear fade would seem to stall at first and then snap through the dimmest levels.
            let direction: Direction = distance > 0 ? .up : .down
            let octave = direction == .up ? max(position, 1) * 2 : position / 2
            let isLarge = direction == .up ? octave < Double(target) : octave > Double(target)
            let waypoint = isLarge ? octave : Double(target)
            let frames = isLarge ? Self.octaveFrames : min(4 + abs(distance), Self.longestMove).rounded()

            let span = direction == .up ? floorDuty - position : position
            let duration = frames * Self.frame * 1000 * span / abs(waypoint - position)
            start(direction, milliseconds: min(Int(duration.rounded()), Self.slowestFade - 1), now: now)
            land(afterFrames: frames)
        }
    }

    private mutating func start(_ direction: Direction, milliseconds: Int, now: TimeInterval) {
        let brightness: Double
        switch direction {
        case .down: brightness = 0
        case .up: brightness = MacOSFloor.brightnesses.first { $0 != writtenBrightness } ?? 0
        }
        backlight.fade(to: brightness, milliseconds: milliseconds, commit: false)
        writtenBrightness = brightness
        fade = Fade(
            direction: direction,
            // An unlit LED is switched on at half a tick, the smallest level the daemon represents.
            origin: direction == .up ? max(position, 0.5) : position,
            destination: direction == .up ? floorDuty : 0,
            milliseconds: max(milliseconds, 1),
            start: now
        )
    }

    /// Lands halfway between two evaluations, where up to 8 ms of timer jitter changes nothing.
    private mutating func land(afterFrames frames: Double) {
        guard let fade else { return }
        nextStep = fade.start + (max(frames.rounded(), Self.minimumFrames) + 0.5) * Self.frame
    }

    // MARK: - Disturbances

    /// The LEDs are nowhere near the model: another writer, or the daemon switched the backlight off
    /// (display asleep, lid closed) and is ignoring writes.
    private mutating func recover(duty: Int, now: TimeInterval) -> HoldOutcome? {
        if let brightness = overridingBrightness(now: now) {
            return .overridden(brightness: brightness)
        }

        position = Double(duty)
        nextStep = now
        guard duty == 0 else { return nil }

        // Rest on "off" between attempts: the daemon reapplies the last write when it wakes the
        // backlight, and the floor brightness would show up as a flash.
        if fade?.direction != .down {
            start(.down, milliseconds: 1, now: now)
        }
        let backoff = min(Self.firstBackoff * pow(2, Double(failures)), Self.maximumBackoff)
        failures += 1
        nextStep = now + backoff
        return .wake(at: nextStep)
    }
}
