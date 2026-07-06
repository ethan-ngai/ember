import SwiftUI

@main
/// Menu bar app entry point.
struct emberApp: App {
    @StateObject private var model = EmberAppModel()

    var body: some Scene {
        MenuBarExtra("Ember", image: "MenuBarIcon") {
            MenuBarContentView(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Settings", id: "settings") {
            PreferencesView(model: model)
        }
        .windowResizability(.contentSize)
    }
}
