//
//  ValidationRelayApp.swift
//  ValidationRelay
//
//  Created by James Gill on 3/24/24.
//

import SwiftUI

@main
struct ValidationRelayApp: App {
    @StateObject private var relayConnectionManager = RelayConnectionManager()

    init() {
        // Runs before any view reads the stored value.
        MacIdentityStore.setDefaultIfNeeded()
        // Dragging the screen closes the keyboard, as in Settings.
        UIScrollView.appearance().keyboardDismissMode = .onDrag
        HealthMonitor.shared.start()
        UpdateChecker.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ContentView(relayConnectionManager: relayConnectionManager)
        }
    }
}
