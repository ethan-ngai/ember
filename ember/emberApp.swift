//
//  emberApp.swift
//  ember
//
//  Created by Ethan Ngai on 4/29/26.
//

import SwiftUI

@main
/// Ember runs as a menu bar utility because keyboard brightness control should stay available without a foreground window.
struct emberApp: App {
    @StateObject private var model = EmberAppModel()

    var body: some Scene {
        MenuBarExtra("Ember", systemImage: model.preferences.isEnabled ? "keyboard.badge.ellipsis" : "keyboard") {
            MenuBarContentView(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView(model: model)
        }

        Window("Settings", id: "settings") {
            PreferencesView(model: model)
        }
        .windowResizability(.contentSize)
    }
}
