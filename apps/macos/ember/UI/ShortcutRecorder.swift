import Carbon.HIToolbox
import SwiftUI

/// Shows a global shortcut as key tiles; click it to press a new one.
struct HotKeyRecorder: View {
    let hotKey: HotKey?
    @Binding var isRecording: Bool
    /// Nil removes the shortcut. The parent ends the recording.
    let onRecord: (HotKey?) -> Void

    var body: some View {
        RecorderButton(
            prompt: "Press keys…", isSet: hotKey != nil, isRecording: $isRecording, onClear: { onRecord(nil) }
        ) { event in
            guard event.type == .keyDown else { return true }
            guard let hotKey = HotKey(event: event) else { return false }
            onRecord(hotKey)
            return true
        } label: {
            if let hotKey { KeyTiles(hotKey: hotKey) }
        }
    }
}

/// The same for modifiers alone, recorded once they are let go.
struct ModifierRecorder: View {
    let modifiers: Set<ShortcutModifier>
    @Binding var isRecording: Bool
    /// An empty set turns the shortcut off. The parent ends the recording.
    let onRecord: (Set<ShortcutModifier>) -> Void

    @State private var held: Set<ShortcutModifier> = []

    var body: some View {
        RecorderButton(
            prompt: "Hold keys…", isSet: !modifiers.isEmpty, isRecording: $isRecording, onClear: { onRecord([]) }
        ) { event in
            guard event.type == .flagsChanged else { return false }
            let current = Set(event.modifierFlags)
            if !current.isEmpty {
                held.formUnion(current)
            } else if !held.isEmpty {
                onRecord(held)
            }
            return true
        } label: {
            ModifierTiles(modifiers: modifiers)
        }
        .onChange(of: isRecording) { held = [] }
    }
}

/// Click to record, Esc to cancel, Delete or the hover button to remove.
private struct RecorderButton<Label: View>: View {
    let prompt: String
    let isSet: Bool
    /// Owned by the parent, so that starting one recorder stops the others.
    @Binding var isRecording: Bool
    let onClear: () -> Void
    /// Returns false for keys that cannot be a shortcut.
    let onEvent: (NSEvent) -> Bool
    @ViewBuilder let label: Label

    @State private var monitor: Any?
    @State private var isHovered = false
    @State private var rejections = 0

    var body: some View {
        HStack(spacing: 6) {
            if isSet, isHovered, !isRecording {
                CloseButton(title: "Remove", action: onClear).transition(.pop)
            }
            ZStack(alignment: .trailing) {
                if isSet, !isRecording {
                    Button { isRecording = true } label: {
                        label
                            .padding(4)
                            .background(isHovered ? .hoveredTile : .clear, in: .rect(cornerRadius: 9))
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle(scale: 0.95))
                    .transition(.pop)
                } else {
                    Button(isRecording ? prompt : "Record") { isRecording.toggle() }
                        .transition(.pop)
                }
            }
            .modifier(Shake(count: Double(rejections)))
            .motion(.linear(duration: 0.3), value: rejections)
            .help(isRecording ? "Esc cancels, Delete removes" : "Click to change")
        }
        .motion(value: isRecording)
        .motion(value: isSet)
        .motion(.touch, value: isHovered)
        .onHover { isHovered = $0 }
        .onChange(of: isRecording) { isRecording ? listen() : stopListening() }
        .onDisappear {
            stopListening()
            isRecording = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            isRecording = false
        }
    }

    private func listen() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let isPlainKey = event.type == .keyDown && Set(event.modifierFlags).isEmpty
            switch Int(event.keyCode) {
            case kVK_Escape where isPlainKey: isRecording = false
            case kVK_Delete where isPlainKey: onClear()
            default:
                if !onEvent(event) {
                    NSSound.beep()
                    rejections += 1
                }
            }
            return event.type == .keyDown ? nil : event
        }
    }

    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Shakes its view from side to side each time `count` goes up by one.
private nonisolated struct Shake: GeometryEffect {
    var count: Double

    var animatableData: Double {
        get { count }
        set { count = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(count * 6 * .pi), y: 0))
    }
}
