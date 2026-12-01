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
                .task {
                    // 首屏先出来，再把 3D 观琴页放到后台加载并预热。第一个锚点那
                    // 一下顿挫来自页面首次触发的一次性开销，提前付掉就不会落到
                    // 用户点锚点的那一刻。
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    SplatPreloader.shared.start()
                }
        }
    }
}
