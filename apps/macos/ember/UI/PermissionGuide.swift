import SwiftUI

/// Floats below System Settings while the user grants Ember access, with an icon to drag into its list.
final class PermissionGuide {
    private let onGranted: () -> Void
    private var panel: NSPanel?
    private var timer: Timer?
    private var hasSeenSettings = false

    init(onGranted: @escaping () -> Void) {
        self.onGranted = onGranted
    }

    func start() {
        stop()
        guard !BrightnessKeyTap.isPermitted else { return onGranted() }
        BrightnessKeyTap.openPermissionSettings()
        panel = makePanel()
        // Nothing announces a grant or a move of another app's window.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
        hasSeenSettings = false
    }

    private func update() {
        if BrightnessKeyTap.isPermitted {
            stop()
            return onGranted()
        }
        let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
        guard let settings else {
            if hasSeenSettings { stop() }
            return
        }
        hasSeenSettings = true
        // Also out of the way of the password prompt, which belongs to another app.
        guard settings.isActive, let window = Self.windowFrame(of: settings) else {
            panel?.orderOut(nil)
            return
        }
        place(below: window)
    }

    private func place(below window: NSRect) {
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: window.midX, y: window.midY)) }
        let lowest = (screen ?? NSScreen.main)?.visibleFrame.minY ?? 0
        let origin = NSPoint(
            x: (window.midX - panel.frame.width / 2).rounded(),
            // Over the window's lower edge where there is no room below it.
            y: max(window.minY - panel.frame.height - 10, lowest + 10).rounded()
        )
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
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
        let content = NSHostingView(rootView: PermissionGuideView { [weak self] in self?.stop() })
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        return panel
    }
}

struct PermissionGuideView: View {
    let onClose: () -> Void

    /// The list lost its switches in macOS 27.3, which offers access to single apps first.
    private var nextStep: String {
        if #available(macOS 27.3, *) {
            "If macOS asks, choose Override System Protections."
        } else {
            "If it is already there, just turn it on."
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            DraggableApp()
                .frame(width: 56, height: 56)
                .help("Drag into the list")
                .accessibilityLabel("Ember, drag into the list")
            VStack(alignment: .leading, spacing: 2) {
                Label("Drag Ember into the list", systemImage: "arrow.up")
                    .font(.headline)
                Text(nextStep)
                    .font(.callout)
                    .foregroundStyle(.detail)
            }
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(Metrics.panelPadding)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.tile) }
        .fixedSize()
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
