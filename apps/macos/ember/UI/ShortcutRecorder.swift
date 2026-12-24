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
            guard event.type == .keyDown else { return }
            if let hotKey = HotKey(event: event) { onRecord(hotKey) } else { NSSound.beep() }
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
            guard event.type == .flagsChanged else { return NSSound.beep() }
            let current = Set(event.modifierFlags)
            if !current.isEmpty {
                held.formUnion(current)
            } else if !held.isEmpty {
                onRecord(held)
            }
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
    let onEvent: (NSEvent) -> Void
    @ViewBuilder let label: Label

    @State private var monitor: Any?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            if isSet, isHovered, !isRecording {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
            Button { isRecording.toggle() } label: {
                Group {
                    if isRecording {
                        Text(prompt).foregroundStyle(Color.ember)
                    } else if isSet {
                        label
                    } else {
                        Text("Record").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(minWidth: isSet && !isRecording ? 0 : 72, minHeight: 28)
                .background(isHovered ? .tile : .clear, in: .rect(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(isRecording ? .ember : .tile)
                }
                .contentShape(.rect)
            }
            .buttonStyle(BareButtonStyle())
            .help(isRecording ? "Esc cancels, Delete removes" : "Click to change")
        }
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
            default: onEvent(event)
            }
            return event.type == .keyDown ? nil : event
        }
    }

    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// `plain` fades disabled buttons, on top of the fade of the row they are in.
private struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
