import SwiftUI

/// The menu for a right click or Control-click on the menu bar icon. `MenuBarExtra` only handles plain clicks
/// and does not expose its status item, so this catches the others on their way to the item's window.
final class StatusItemMenu {
    private let model: AppModel
    private let updater: Updater
    private let openSettings: () -> Void
    private var monitor: Any?

    init(model: AppModel, updater: Updater, openSettings: @escaping () -> Void) {
        self.model = model
        self.updater = updater
        self.openSettings = openSettings
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let window = event.window, let button = Self.statusBarButton(in: window.contentView)
            else { return event }
            show(below: button, in: window)
            return nil
        }
    }

    private static func statusBarButton(in view: NSView?) -> NSStatusBarButton? {
        (view as? NSStatusBarButton) ?? view?.subviews.lazy.compactMap(statusBarButton).first
    }

    private func show(below button: NSStatusBarButton, in window: NSWindow) {
        model.adoptSystemLevel()
        let menu = NSMenu()
        menu.autoenablesItems = false
        let toggle = add(model.level.isDim ? "Turn Off Dimming" : "Turn On Dimming", #selector(toggleDimming), to: menu)
        toggle.isEnabled = model.isSupported
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings), key: ",", to: menu)
        let update = updater.availableVersion.map { "Update to Ember \($0)…" } ?? "Check for Updates…"
        add(update, #selector(checkForUpdates), to: menu).isEnabled = updater.isEnabled
        menu.addItem(.separator())
        add("Quit Ember", #selector(quit), key: "q", to: menu)

        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: window.frame.minX, y: window.frame.minY - 4), in: nil)
        button.highlight(false)
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleDimming() { model.setDimming(!model.level.isDim) }

    @objc private func showSettings() {
        openSettings()
        // Menu bar apps are never frontmost by themselves.
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func checkForUpdates() { updater.check() }

    @objc private func quit() { NSApp.terminate(nil) }
}
