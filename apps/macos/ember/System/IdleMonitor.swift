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

    /// Leaves the pointer out when noticing the return. It still puts off being idle.
    var wakesOnlyForTyping = false {
        didSet { if wakesOnlyForTyping != oldValue { check() } }
    }

    enum Input { case any, typing }

    private let secondsSince: @MainActor (Input) -> TimeInterval
    private let onChange: (_ isIdle: Bool) -> Void
    private var lastWake: TimeInterval = -.infinity
    private var isIdle = false
    private var timer: Timer?

    init(
        secondsSince: @escaping @MainActor (Input) -> TimeInterval = IdleMonitor.systemSecondsSince,
        onChange: @escaping (_ isIdle: Bool) -> Void
    ) {
        self.secondsSince = secondsSince
        self.onChange = onChange
    }

    /// Counts as input, for changes the user should see whichever way they were made.
    func wake() {
        lastWake = ProcessInfo.processInfo.systemUptime
        check()
    }

    /// Unlike an event monitor, this needs no permission.
    static func systemSecondsSince(_ input: Input) -> TimeInterval {
        let types: [CGEventType] = switch input {
        // Swift has no name for `kCGAnyInputEventType`.
        case .any: [CGEventType(rawValue: ~0)!]
        case .typing: [.keyDown, .flagsChanged]
        }
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()!
    }

    private func check() {
        timer?.invalidate()
        timer = nil
        guard let timeout else { return report(false) }

        let idle = min(
            secondsSince(isIdle && wakesOnlyForTyping ? .typing : .any),
            ProcessInfo.processInfo.systemUptime - lastWake
        )
        report(idle >= timeout)

        // While in use, look again only when the time could be up. While idle, notice the return promptly.
        let timer = Timer(timeInterval: isIdle ? 0.15 : max(timeout - idle, 0) + 0.05, repeats: false) { [weak self] _ in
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
