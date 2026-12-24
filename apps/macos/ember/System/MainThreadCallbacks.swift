import Foundation

// Foundation does not know that these callbacks arrive on the main thread; the wrappers vouch for it.

extension NotificationCenter {
    /// Observes for as long as the app runs.
    func observe(_ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) {
        _ = addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated(handler)
        }
    }
}

extension Timer {
    /// Fires on the main run loop, also while a menu is open or a slider is dragged.
    static func onMain(
        at date: Date, every interval: TimeInterval? = nil, tolerance: TimeInterval = 0,
        _ handler: @escaping @MainActor () -> Void
    ) -> Timer {
        let timer = Timer(fire: date, interval: interval ?? 0, repeats: interval != nil) { _ in
            MainActor.assumeIsolated(handler)
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
