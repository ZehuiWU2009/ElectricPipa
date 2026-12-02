// Created by Zehui Wu (吴泽荟) on 2026/10/20.

import SwiftUI

@main
struct ElectricPipaApp: App {
    @StateObject private var audio = AudioEngine()

    var body: some Scene {
        WindowGroup {
            PipaView()
                .environmentObject(audio)
                .preferredColorScheme(.light)
        }
    }
}
