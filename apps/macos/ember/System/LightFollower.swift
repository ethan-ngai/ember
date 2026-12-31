import Foundation

/// Decides when the light has changed enough to follow.
nonisolated struct LightGate {
    struct Pace {
        /// Smallest change of the amount worth following.
        let threshold: Double
        /// Changed readings in a row before following.
        let readings: Int
        /// Seconds between readings while resting.
        let interval: TimeInterval
        /// Change of the slider position per `LightFollower.glideInterval`.
        let step: Double
    }

    private var readings = 0

    mutating func accepts(_ reading: Double, after amount: Double, pace: Pace) -> Bool {
        readings = abs(reading - amount) >= pace.threshold ? readings + 1 : 0
        guard readings >= pace.readings else { return false }
        readings = 0
        return true
    }
}

nonisolated extension LightSource {
    var pace: LightGate.Pace {
        switch self {
        // A held level must not twitch with every shadow: wait for a clear, lasting change.
        case .room: .init(threshold: 0.03, readings: 3, interval: 1, step: 0.015)
        // Mostly the user pressing a key, who expects to see it work.
        case .screen: .init(threshold: 0.01, readings: 1, interval: 0.2, step: 0.05)
        }
    }
}

/// The light Ember follows, and where that has brought the slider.
nonisolated struct FollowedLight: Equatable {
    var amount: Double
    var position: Double

    init(amount: Double, curve: LightCurve) {
        self.amount = amount
        position = curve.position(at: amount)
    }

    /// Moves straight to the new position. Going through the amounts in between instead would flash the keys
    /// on the way from dark to daylight if a stop between them is bright.
    ///
    /// - Returns: whether there is more to go.
    mutating func glide(along curve: LightCurve, by step: Double) -> Bool {
        let distance = curve.position(at: amount) - position
        guard abs(distance) > step else {
            position = curve.position(at: amount)
            return false
        }
        position += distance > 0 ? step : -step
        return true
    }
}

/// Watches a source of light.
///
/// It asks instead of subscribing: the light sensor announces changes several times a second even in steady
/// light, which would wake the app more often than this does.
final class LightFollower {
    static let glideInterval: TimeInterval = 0.05

    /// Nil stops following.
    var source: LightSource? {
        didSet {
            guard source != oldValue else { return }
            gate = LightGate()
            isGliding = false
            schedule()
        }
    }

    private let read: (LightSource) -> Double?
    private let amount: () -> Double?
    private let accept: (_ amount: Double) -> Void
    private let glide: (_ step: Double) -> Bool
    private var gate = LightGate()
    private var isGliding = false
    private var timer: Timer?

    /// - Parameters:
    ///   - amount: the last accepted one, if any.
    ///   - glide: moves the level a step towards it; returns whether there is more to go.
    init(
        read: @escaping (LightSource) -> Double?, amount: @escaping () -> Double?,
        accept: @escaping (_ amount: Double) -> Void, glide: @escaping (_ step: Double) -> Bool
    ) {
        self.read = read
        self.amount = amount
        self.accept = accept
        self.glide = glide
    }

    private func check() {
        guard let source else { return }
        let pace = source.pace
        // A source that reacts at once may also change course at once.
        if !isGliding || pace.readings == 1, let reading = read(source) {
            if amount().map({ gate.accepts(reading, after: $0, pace: pace) }) ?? true {
                accept(reading)
                isGliding = true
            }
        }
        if isGliding { isGliding = glide(pace.step) }
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        timer = source.map { source in
            let interval = isGliding ? Self.glideInterval : source.pace.interval
            return Timer.onMain(at: .now + interval, tolerance: isGliding ? 0 : interval / 5) { [weak self] in
                self?.check()
            }
        }
    }
}
