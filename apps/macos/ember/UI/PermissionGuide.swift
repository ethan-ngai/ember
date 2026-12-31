import SwiftUI

/// Floats next to System Settings and shows the steps there while the user grants Ember access.
final class PermissionGuide {
    private let onGranted: () -> Void
    private var panel: NSPanel?
    private var timer: Timer?
    private var clickMonitor: Any?
    private var dragLink: CADisplayLink?
    private var hasSeenSettings = false
    private var instructions = PermissionInstructions.current

    init(onGranted: @escaping () -> Void) {
        self.onGranted = onGranted
    }

    func start() {
        stop()
        guard !BrightnessKeyTap.isPermitted else { return onGranted() }
        // Before the list opens, so that it already offers Ember.
        BrightnessKeyTap.requestPermission()
        BrightnessKeyTap.openPermissionSettings()
        instructions = .current
        panel = makePanel()
        // Nothing announces a grant or a move of another app's window.
        timer = Timer.onMain(at: .now + 0.2, every: 0.2) { [weak self] in self?.update() }
        // The timer is too slow to keep up with a window being dragged.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.followDrag()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        endDrag()
        if let panel { Self.fade(panel, to: 0) { panel.close() } }
        panel = nil
        hasSeenSettings = false
    }

    private func update() {
        if BrightnessKeyTap.isPermitted {
            stop()
            return onGranted()
        }
        guard let settings = Self.settings else {
            if hasSeenSettings { stop() }
            return
        }
        hasSeenSettings = true
        // After choosing single apps by mistake, other steps lead on.
        if instructions != .current {
            instructions = .current
            panel?.close()
            panel = makePanel()
        }
        // Also out of the way of the password prompt, which belongs to another app.
        guard settings.isActive, let window = Self.windowFrame(of: settings) else {
            panel?.orderOut(nil)
            return
        }
        place(at: window)
    }

    /// Moves along with every frame for as long as the mouse button is down.
    private func followDrag() {
        endDrag()
        guard let panel, panel.isVisible else { return }
        dragLink = panel.displayLink(target: self, selector: #selector(dragFrame))
        dragLink?.add(to: .main, forMode: .common)
    }

    @objc private func dragFrame() {
        if let settings = Self.settings, let window = Self.windowFrame(of: settings) { place(at: window) }
        if NSEvent.pressedMouseButtons & 1 == 0 { endDrag() }
    }

    private func endDrag() {
        dragLink?.invalidate()
        dragLink = nil
    }

    private func place(at window: NSRect) {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: window.midX, y: window.midY)) }
        let visible = (screen ?? NSScreen.main)?.visibleFrame ?? window
        let gap: CGFloat = 10
        var origin = NSPoint(
            x: window.midX - panel.frame.width / 2,
            // Over the window's lower edge where there is no room below it.
            y: max(window.minY - panel.frame.height - gap, visible.minY + gap)
        )
        // Beside it if possible: the sheets with the buttons to click reach out below the window.
        if instructions != .drag {
            let right = window.maxX + gap, left = window.minX - gap - panel.frame.width
            if right + panel.frame.width <= visible.maxX {
                origin = NSPoint(x: right, y: window.minY)
            } else if left >= visible.minX {
                origin = NSPoint(x: left, y: window.minY)
            }
        }
        origin = NSPoint(x: origin.x.rounded(), y: origin.y.rounded())
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            Self.fade(panel, to: 1)
        }
    }

    private static func fade(_ panel: NSPanel, to alpha: Double, completion: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    private static var settings: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
    }

    /// The largest window, in AppKit's coordinates. Frames, unlike titles, need no permission to read.
    private static func windowFrame(of app: NSRunningApplication) -> NSRect? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] ?? []
        let frames = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID] as? pid_t == app.processIdentifier,
                  window[kCGWindowLayer] as? Int == 0,
                  let bounds = window[kCGWindowBounds] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard var frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }),
              let primary = NSScreen.screens.first else { return nil }
        frame.origin.y = primary.frame.height - frame.maxY
        return frame
    }

    private func makePanel() -> NSPanel {
        // Not activating, or System Settings would lose focus with every click.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let content = NSHostingView(rootView: PermissionGuideView(instructions: instructions) { [weak self] in self?.stop() })
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        return panel
    }
}

enum PermissionInstructions {
    /// Up to macOS 27.2: a list that takes dropped apps.
    case drag
    /// From macOS 27.3, whose list no longer does.
    case add
    /// Ember may only control single apps so far.
    case extend

    static var current: Self {
        guard #available(macOS 27.3, *) else { return .drag }
        return BrightnessKeyTap.isLimited ? .extend : .add
    }

    /// macOS can keep showing an entry, turned on, that it no longer accepts. Only adding Ember anew helps then, and
    /// nothing tells Ember that it is listed.
    var remedy: LocalizedStringKey? {
        self == .add ? "Already listed? Remove **Ember** with **−** first." : nil
    }

    /// Texts in bold are the names in System Settings.
    var steps: [LocalizedStringKey] {
        switch self {
        case .drag: []
        case .add: [
            "Click **+** below the list and choose **Ember**.",
            "Click **Override System Protections**, not Choose Apps.",
            "Click **OK** on each warning, then **Allow**.",
        ]
        case .extend: [
            "Click **ⓘ** next to **Ember**.",
            "Turn on **Control Your Entire Mac and All Apps**.",
        ]
        }
    }
}

struct PermissionGuideView: View {
    let instructions: PermissionInstructions
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if instructions == .drag { drag } else { steps }
            CloseButton(title: "Close", action: onClose).font(.title3)
        }
        .padding(Metrics.panelPadding)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.tile) }
        .fixedSize()
    }

    private var drag: some View {
        HStack(spacing: 14) {
            DraggableApp()
                .frame(width: 56, height: 56)
                .help("Drag into the list")
                .accessibilityLabel("Ember, drag into the list")
            VStack(alignment: .leading, spacing: 2) {
                Label("Drag Ember into the list", systemImage: "arrow.up")
                    .font(.headline)
                Text("If it is already there, just turn it on.")
                    .font(.callout)
                    .foregroundStyle(.detail)
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let remedy = instructions.remedy {
                Text(remedy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(instructions.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.detail)
                    Text(step)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Text("The warnings cover everything this access allows. Ember only uses it for the brightness keys.")
                .font(.callout)
                .foregroundStyle(.detail)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .frame(width: 270, alignment: .leading)
    }
}

/// Ember's icon, dragged like the app itself in Finder.
private struct DraggableApp: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    /// Not `onDrag`, which offers a promise where System Settings expects a plain file URL.
    final class DragView: NSView, NSDraggingSource {
        private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

        override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        // Has to be handled for the drag events to follow.
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(
            _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
        ) -> NSDragOperation {
            // Never a move: dropped on Finder by accident, that would relocate the app.
            context == .outsideApplication ? [.copy, .link, .generic] : []
        }
    }
}
