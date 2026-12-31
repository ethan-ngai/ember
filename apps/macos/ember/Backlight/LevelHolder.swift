import Foundation

/// Keeps the LEDs at a duty below the lowest one macOS will hold.
///
/// Pure state machine: the caller supplies the time and calls `tick` again when asked.
nonisolated protocol LevelHolder {
    var target: Int { get }

    mutating func retarget(_ newTarget: Int, now: TimeInterval)
    mutating func tick(now: TimeInterval) -> HoldOutcome

    /// Call when the daemon reports a brightness other than the ones Ember writes.
    /// - Returns: the brightness to yield to, if someone chose it.
    func overridingBrightness(now: TimeInterval) -> Double?

    /// Ends the hold with a fade by the daemon, starting from what the keys show. May block for 0.2 s.
    func handOver(to brightness: Double, milliseconds: Int, commit: Bool)
}

nonisolated enum HoldOutcome: Equatable {
    case wake(at: TimeInterval)
    /// Something else set the brightness; the holder has stopped writing.
    case overridden(brightness: Double)
}

/// The dimmest light macOS holds by itself.
nonisolated enum MacOSFloor {
    /// Written brightnesses that all resolve to the floor. There are two because the daemon drops a
    /// write that repeats the previous brightness, which would otherwise block consecutive upward fades.
    static let brightnesses = [0.0010, 0.0012]

    /// Whether something other than Ember must have set it. Never 0, which the daemon also reports
    /// whenever it blanks the keyboard.
    static func isForeign(_ brightness: Double) -> Bool {
        brightness > 0 && !brightnesses.contains { abs($0 - brightness) < 0.0001 }
    }

    /// Fades to the floor and finds its duty to about 0.05 ticks. It varies by model and falls between two
    /// ticks. Blocks for up to 0.7 s.
    /// - Returns: nil while the backlight is blanked or changing by itself; try again later.
    static func measureDuty(of backlight: KeyboardBacklight) -> Double? {
        backlight.fade(to: brightnesses[0], milliseconds: 100, commit: false)
        usleep(200_000)
        guard let floor = backlight.duty, floor > 1 else { return nil }

        // Fade so slowly that the time to the first change of the register gives the fraction.
        let milliseconds = 20_000.0
        let start = DispatchTime.now().uptimeNanoseconds
        backlight.fade(to: 0, milliseconds: Int(milliseconds), commit: false)
        var elapsed = 0.0
        while backlight.duty == floor, elapsed < 500 {
            usleep(1000)
            elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        backlight.fade(to: brightnesses[1], milliseconds: 0, commit: false)
        usleep(50_000)

        // Anything else means the backlight was still waking up or went dark during the measurement.
        guard backlight.duty == floor, elapsed < 500 else { return nil }
        let edge = Double(floor) - 0.5
        return edge / (1 - elapsed / milliseconds)
    }
}
