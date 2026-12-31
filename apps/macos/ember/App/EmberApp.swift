import SwiftUI

@main
struct EmberApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(model: delegate.model, updater: delegate.updater)
        } label: {
            MenuBarLabel(model: delegate.model, updater: delegate.updater)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: delegate.model, updater: delegate.updater)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", action: delegate.updater.check)
                    .disabled(!delegate.updater.isEnabled)
            }
            // The File menu only exists if something is in it.
            CommandGroup(replacing: .newItem) {
                Button("Copy Diagnostics", action: delegate.model.copyDiagnostics)
            }
            // The standard item opens a help book, which Ember does not have.
            CommandGroup(replacing: .help) {
                Link("Ember Help", destination: URL(string: "https://github.com/ethan-ngai/ember#readme")!)
            }
        }
    }
}

private struct MenuBarLabel: View {
    let model: AppModel
    let updater: Updater
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var menu: StatusItemMenu?
    /// On the way from one opacity to the other; nil at rest.
    @State private var fading: Double?
    @State private var fade: Task<Void, Never>?

    var body: some View {
        let isDimming = model.isHolding
        Image(nsImage: model.settings.menuBarIcon.menuBarImage(opacity: fading ?? Self.opacity(isDimming: isDimming)))
            .accessibilityLabel(isDimming ? "Ember, dimming" : "Ember")
            .onAppear {
                if menu == nil { menu = StatusItemMenu(model: model, updater: updater, openSettings: openSettings) }
            }
            .onChange(of: isDimming) { fadeIcon(isDimming: isDimming) }
    }

    /// Faded while macOS is in charge, like the system's own switched-off status icons.
    private static func opacity(isDimming: Bool) -> Double { isDimming ? 1 : 0.45 }

    /// By hand, because the menu bar does not animate its label.
    private func fadeIcon(isDimming: Bool) {
        fade?.cancel()
        guard !reduceMotion else { return fading = nil }
        let start = fading ?? Self.opacity(isDimming: !isDimming), end = Self.opacity(isDimming: isDimming)
        fading = start
        fade = Task {
            for step in 1...10 {
                guard (try? await Task.sleep(for: .milliseconds(16))) != nil else { return }
                fading = start + (end - start) * Double(step) / 10
            }
            fading = nil
        }
    }
}

private extension MenuBarIcon {
    /// The menu bar ignores view modifiers on its label, so the opacity has to be in the image.
    func menuBarImage(opacity: Double) -> NSImage {
        let icon = symbol.map { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? NSImage(named: "MenuBarIcon")
        guard let icon else { return NSImage() }
        let image = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: opacity)
            return true
        }
        image.isTemplate = true
        return image
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Unit tests are hosted by the app; they must not drive the developer's keyboard.
    let model = NSClassFromString("XCTestCase") == nil
        ? AppModel(
            backlight: Result { () throws(BacklightProblem) in try SystemKeyboardBacklight() },
            store: SettingsStore(defaults: .standard)
        )
        : AppModel(backlight: .failure(.noBacklitKeyboard), store: SettingsStore(defaults: UserDefaults()))

    let updater = Updater()

    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        updater.start()

        // `kill` and some updaters skip `applicationWillTerminate`, which hands the backlight back.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.activate()
        terminationSignal = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
