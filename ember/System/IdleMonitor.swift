import CoreGraphics
import Foundation

/// Reports when nobody has touched the keyboard or pointer for a while, and when they are back.
///
/// macOS does this by itself, except while Ember holds a level.
final class IdleMonitor {
    /// Nil stops watching.
    var timeout: TimeInterval? {
        didSet { if timeout != oldValue { check() } }
    }

    private let onChange: (_ isIdle: Bool) -> Void
    private var isIdle = false
    private var timer: Timer?

    init(onChange: @escaping (_ isIdle: Bool) -> Void) {
        self.onChange = onChange
    }

    private func check() {
        timer?.invalidate()
        timer = nil
        guard let timeout else { return report(false) }

        // Swift has no name for `kCGAnyInputEventType`. Unlike an event monitor, this needs no permission.
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        report(idle >= timeout)

        // While in use, look again only when the time could be up. While idle, notice the return promptly.
        let timer = Timer(timeInterval: isIdle ? 0.15 : timeout - idle + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = isIdle ? 0.03 : min(timeout * 0.05, 1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func report(_ isIdle: Bool) {
        guard isIdle != self.isIdle else { return }
        self.isIdle = isIdle
        onChange(isIdle)
    }
}
