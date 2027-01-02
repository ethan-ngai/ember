import SwiftUI

extension View {
    /// Reports whether any of the view's window can be seen.
    ///
    /// SwiftUI keeps a closed window's views and goes on updating them, which `onDisappear` does not tell.
    func onScreenPresence(_ action: @escaping (_ isOnScreen: Bool) -> Void) -> some View {
        background(ScreenPresence(action: action).accessibilityHidden(true))
    }
}

extension EnvironmentValues {
    /// Whether any of the window can be seen, where the window keeps track of it.
    @Entry var isOnScreen = true
}

/// Reads the light twice a second, as long as somebody can see it.
struct LightTimeline<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.isOnScreen) private var isOnScreen

    var body: some View {
        TimelineView(Schedule(isPaused: !isOnScreen)) { _ in content() }
    }

    private nonisolated struct Schedule: TimelineSchedule {
        let isPaused: Bool

        func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
            isPaused ? AnySequence([start]) : AnySequence(sequence(first: start) { $0 + 0.5 })
        }
    }
}

private struct ScreenPresence: NSViewRepresentable {
    let action: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) { probe.action = action }

    final class Probe: NSView {
        var action: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            let center = NotificationCenter.default, name = NSWindow.didChangeOcclusionStateNotification
            center.removeObserver(self, name: name, object: nil)
            guard let window else { return }
            center.addObserver(self, selector: #selector(occlusionChanged), name: name, object: window)
        }

        @objc private func occlusionChanged() {
            guard let window else { return }
            action?(window.occlusionState.contains(.visible))
        }
    }
}
