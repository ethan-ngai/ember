import Foundation

/// Decides when the light has changed enough to follow.
nonisolated struct LightGate {
    struct Pace {
        /// Smallest change of the amount worth following.
        let threshold: Double
        /// Seconds a change has to last before following.
        let patience: TimeInterval
        /// Seconds between readings while the light is steady.
        let interval: TimeInterval
        /// Change of the slider position per `LightFollower.glideInterval`.
        let step: Double
    }

    private var changedAt: TimeInterval?

    /// Whether a change is waiting to prove that it lasts.
    var isWaiting: Bool { changedAt != nil }

    mutating func accepts(_ reading: Double, after amount: Double, pace: Pace, now: TimeInterval) -> Bool {
        guard abs(reading - amount) >= pace.threshold else {
            changedAt = nil
            return false
        }
        let start = changedAt ?? now
        guard now - start >= pace.patience else {
            changedAt = start
            return false
        }
        changedAt = nil
        return true
    }
}

nonisolated extension LightSource {
    var pace: LightGate.Pace {
        switch self {
        // A held level must not twitch with every shadow: wait for a clear, lasting change.
        case .room: .init(threshold: 0.03, patience: 0.4, interval: 0.5, step: 0.03)
        // Mostly the user pressing a key, who expects to see it work.
        case .screen: .init(threshold: 0.01, patience: 0, interval: 0.2, step: 0.05)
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
    /// Seconds between readings while a change is waiting to prove that it lasts.
    private static let waitingInterval: TimeInterval = 0.1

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
        // Also during a glide: light often changes in stages, and the next one should not have to wait for it.
        if let reading = read(source) {
            let now = ProcessInfo.processInfo.systemUptime
            if amount().map({ gate.accepts(reading, after: $0, pace: pace, now: now) }) ?? true {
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
            let interval = isGliding ? Self.glideInterval : gate.isWaiting ? Self.waitingInterval : source.pace.interval
            return Timer.onMain(at: .now + interval, tolerance: isGliding ? 0 : interval / 5) { [weak self] in
                self?.check()
            }
        }
    }
}
