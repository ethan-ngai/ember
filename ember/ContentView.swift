//
//  ContentView.swift
//  ember
//
//  Created by Ethan Ngai on 4/29/26.
//

import SwiftUI

/// Legacy entry view is retained for previews and tests now that the app itself lives in the menu bar.
struct ContentView: View {
    var body: some View {
        VStack {
            Image(systemName: "keyboard")
                .imageScale(.large)
                .foregroundStyle(.tint)
            Text("Ember")
        }
        .padding()
    }
}
