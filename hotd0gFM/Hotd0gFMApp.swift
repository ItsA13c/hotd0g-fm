//
//  Hotd0gFMApp.swift
//  hotd0gFM
//

import SwiftUI

@main
struct Hotd0gFMApp: App {
    init() {
        LogStore.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
