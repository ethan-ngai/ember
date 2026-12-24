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
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(delegate.model.diagnostics, forType: .string)
                }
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
    @State private var menu: StatusItemMenu?

    var body: some View {
        let isDimming = model.heldDuty != nil
        Image(nsImage: model.settings.menuBarIcon.menuBarImage(isDimming: isDimming))
            .accessibilityLabel(isDimming ? "Ember, dimming" : "Ember")
            .onAppear {
                if menu == nil { menu = StatusItemMenu(model: model, updater: updater) { openSettings() } }
            }
    }
}

private extension MenuBarIcon {
    /// Faded while macOS is in charge, like the system's own switched-off status icons. The menu bar ignores
    /// view modifiers on its label, so that has to be in the image.
    func menuBarImage(isDimming: Bool) -> NSImage {
        let icon = symbol.map { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? NSImage(named: "MenuBarIcon")
        guard let icon else { return NSImage() }
        let image = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: isDimming ? 1 : 0.45)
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
