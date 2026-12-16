// Created by Zehui Wu (吴泽荟) on 2026/11/23.

import SwiftUI
import WebKit
import AVFoundation
import UIKit

/// 3DGS 观琴页的背景音乐。独立的 AVAudioPlayer，和演奏页的 AudioEngine 共用
/// 同一个 AVAudioSession（都用 .playback + .mixWithOthers），互不打断。
/// 音频文件随 App bundle 分发，不进公开仓库。
@MainActor
final class SplatBGMPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    private var player: AVAudioPlayer?

    func start() {
        guard player == nil else { resume(); return }
        guard let url = Bundle.main.url(forResource: "pipa_yu", withExtension: "m4a",
                                        subdirectory: "SplatResources")
                ?? Bundle.main.url(forResource: "pipa_yu", withExtension: "m4a") else {
            print("[ElectricPipa] 找不到背景音乐 pipa_yu.m4a")
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = -1
            p.volume = 0.55
            p.prepareToPlay()
            self.player = p
            p.play()
            isPlaying = true
        } catch {
            print("[ElectricPipa] 背景音乐播放失败：\(error)")
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }
    func resume() {
        guard let p = player, !p.isPlaying else { return }
        p.play()
        isPlaying = true
    }
    func toggle() { isPlaying ? pause() : resume() }
    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }
}

/// 真机上的 3DGS 观琴页。
///
/// 把训练好的 Pipa 高斯泼溅模型用 WebGL 渲染出来，替代照片贴图的那层琴面。
/// 查看器是一段自包含的 HTML：splat 数据以 base64 内嵌其中，运行时不需要
/// 网络，也不需要额外的 JS 或 wasm 文件。WKWebView 从 App bundle 直接读它。
///
/// 这一层只负责显示和手势转视角，不接任何拨弦回调；声音仍由二维演奏页负责。
struct PipaSplatView: UIViewRepresentable {
    @Binding var isBusy: Bool
    @Binding var errorMessage: String?
    @Binding var isReady: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isBusy: $isBusy, errorMessage: $errorMessage, isReady: $isReady)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 内嵌 HTML 不需要网络，禁掉脚本对外部内容的访问。
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false

        let web = Self.makeWebView(configuration: config)
        web.navigationDelegate = context.coordinator

        context.coordinator.web = web
        load(into: web)
        return web
    }

    static func makeWebView(configuration: WKWebViewConfiguration) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.backgroundColor = UIColor.clear
        web.isOpaque = false
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        // 让 WebKit 自己的手势识别器不要把触摸取消掉，否则页面收不到 touchmove，转不动。
        web.scrollView.gestureRecognizers?.forEach { $0.cancelsTouchesInView = false }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // 绑定变化不需要重新加载页面；错误和忙碌状态由 coordinator 推回。
    }

    static func htmlURL() -> URL? {
        // Xcode 里 SplatResources 是普通 group，资源会被平铺到 bundle 根目录；
        // 若以后改成 folder reference，则仍会保留子目录。两种布局都兼容。
        Bundle.main.url(forResource: "pipa_splat_viewer",
                        withExtension: "html",
                        subdirectory: "SplatResources")
            ?? Bundle.main.url(forResource: "pipa_splat_viewer", withExtension: "html")
    }

    private func load(into web: WKWebView) {
        guard let url = Self.htmlURL() else {
            errorMessage = "找不到 pipa_splat_viewer.html 资源"
            isBusy = false
            isReady = true
            return
        }
        do {
            // 把 HTML 直接交给 WKWebView，而不是让它去读 bundle 里的 file:// 路径。
            // 真机上 WebContent 为 App bundle 申请沙箱扩展会失败；这里仍用文件 URL
            // 作为 baseURL，保证内联 blob worker 的 origin 与原来一致。
            let html = try String(contentsOf: url, encoding: .utf8)
            // 强制 WebGL 并锁定中文界面：默认走 WebGPU，iOS WKWebView 上不稳定。
            // baseURL 带 query，viewer 从 location.search 读这两个开关。
            let base = URL(string: url.absoluteString + "?webgl&lang=zh-CN") ?? url
            web.loadHTMLString(html, baseURL: base)
        } catch {
            errorMessage = "读取 pipa_splat_viewer.html 失败：\(error.localizedDescription)"
            isBusy = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var web: WKWebView?
        private var isBusy: Binding<Bool>
        private var errorMessage: Binding<String?>
        private var isReady: Binding<Bool>
        // 每次重新加载作废上一次的轮询，避免旧页面把新页面的按钮提前点亮。
        private var pollGeneration = 0

        init(isBusy: Binding<Bool>, errorMessage: Binding<String?>, isReady: Binding<Bool>) {
            self.isBusy = isBusy
            self.errorMessage = errorMessage
            self.isReady = isReady
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isBusy.wrappedValue = true
            isReady.wrappedValue = false
            errorMessage.wrappedValue = nil
            pollGeneration += 1
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // HTML 加载完成不等于能看：等页面自己报就绪再撤遮罩、放出关闭按钮。
            // 50ms 一问，30s 上限只兜底。
            pollReady(generation: pollGeneration, attemptsLeft: 600)
        }

        private func pollReady(generation: Int, attemptsLeft: Int) {
            guard generation == pollGeneration else { return }
            if attemptsLeft <= 0 {
                // 轮询超时也把遮罩和按钮放出来，别把用户困在页面里。
                isBusy.wrappedValue = false
                isReady.wrappedValue = true
                return
            }
            web?.evaluateJavaScript("!!(window.__pipaState && window.__pipaState().loaded)") { result, _ in
                Task { @MainActor in
                    guard generation == self.pollGeneration else { return }
                    if (result as? Bool) == true {
                        self.isBusy.wrappedValue = false
                        self.isReady.wrappedValue = true
                        // 打开观琴页一律从最初的样子开始：相机回到自转轨道起点，
                        // 上次选中的锚点清掉。即使页面被复用，也不会停在上次的特写上。
                        self.web?.evaluateJavaScript(
                            "window.__pipaResetToStart && window.__pipaResetToStart()") { _, _ in }
                    } else {
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        self.pollReady(generation: generation, attemptsLeft: attemptsLeft - 1)
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isBusy.wrappedValue = false
            isReady.wrappedValue = true
            errorMessage.wrappedValue = error.localizedDescription
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            isBusy.wrappedValue = false
            isReady.wrappedValue = true
            errorMessage.wrappedValue = error.localizedDescription
        }
    }
}

/// 包一层加载提示、背景音乐开关和「开始体验」按钮，直接盖在 3DGS 观琴页上。
/// 按钮交给外部决定去向：从启动页进来时直达演奏，从备用视图进来时
/// 也统一落到演奏，不把用户留在观琴层。
struct PipaSplatSheet: View {
    var onDone: () -> Void
    @StateObject private var bgm = SplatBGMPlayer()
    @State private var isBusy = true
    @State private var isReady = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                PipaSplatView(isBusy: $isBusy, errorMessage: $errorMessage, isReady: $isReady)
                    .ignoresSafeArea()

                if isBusy {
                    // 不透明黑底：页面正在解码高斯点并首次渲染，这段不能让用户看见。
                    ZStack {
                        Color.black.ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView().tint(PipaPalette.cinnabar)
                            Text("正在加载 3D 模型…")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
                if let err = errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28))
                        Text("模型加载失败").font(.system(size: 15, weight: .medium))
                        Text(err).font(.system(size: 11)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.white)
                    .padding(20)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                    .allowsHitTesting(false)
                }
                // 背景音乐开关：模型和「开始体验」按钮一起出现，和它同一套低对比样式。
                // 放左下角，避开右侧竖排导航和热点文字框。
                // 音乐必须等这里才启动：渲染过程本身很吃资源，边渲染边放会明显卡顿。
                if isReady {
                    VStack {
                        Spacer()
                        HStack {
                            Button { bgm.toggle() } label: {
                                Image(systemName: bgm.isPlaying ? "music.note" : "music.note.slash")
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(.white.opacity(0.62))
                                    .frame(width: 30, height: 30)
                                    .background(.black.opacity(0.28), in: Capsule())
                                    .overlay {
                                        Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(bgm.isPlaying ? "关闭背景音乐" : "播放背景音乐")
                            Spacer()
                        }
                        .padding(.leading, 12)
                        .padding(.bottom, 10)
                    }
                    .onAppear { bgm.start() }
                }
            }
            .onDisappear {
                bgm.stop()
            }
            // 标题拿掉：黑底上的浅色字压在琴头上，直接盖住琴身最上面一段。
            // 关闭按钮等模型画出来再淡入，加载期间不抢眼；样式压成低对比的描边小字。
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isReady {
                        Button("开始体验") { onDone() }
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(.white.opacity(0.62))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.28), in: Capsule())
                            .overlay {
                                Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5)
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeIn(duration: 0.5), value: isReady)
            .animation(.easeOut(duration: 0.35), value: isBusy)
        }
    }
}
