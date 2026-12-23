// Created by Zehui Wu (吴泽荟) on 2026/11/23.

import SwiftUI
import WebKit
import AVFoundation
import UIKit

/// Background music for the 3DGS viewing page. A separate AVAudioPlayer sharing the same
/// AVAudioSession as the playing page's AudioEngine (both .playback + .mixWithOthers), so neither interrupts the other.
/// The audio file ships inside the app bundle and is not published to the public repository.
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

/// The 3DGS viewing page on a real device.
///
/// Renders the trained Pipa Gaussian splat with WebGL, replacing the photo-textured instrument layer.
/// The viewer is a self-contained HTML: splat data is embedded as base64, so no network,
/// no extra JS or wasm files are needed at runtime. WKWebView reads it straight from the app bundle.
///
/// This layer only displays the model and handles camera-rotation gestures; no pluck callback is wired here — sound still comes from the 2D playing page.
struct PipaSplatView: UIViewRepresentable {
    @Binding var isBusy: Bool
    @Binding var errorMessage: String?
    @Binding var isReady: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isBusy: $isBusy, errorMessage: $errorMessage, isReady: $isReady)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // The embedded HTML needs no network, so block scripts from reaching external content.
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
        // Keep WebKit's own gesture recognisers from cancelling touches, otherwise the page receives no touchmove and cannot rotate.
        web.scrollView.gestureRecognizers?.forEach { $0.cancelsTouchesInView = false }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // Binding changes do not require reloading the page; errors and busy state are pushed back by the coordinator.
    }

    static func htmlURL() -> URL? {
        // In Xcode, SplatResources is a plain group, so resources are flattened into the bundle root;
        // if it is later switched to a folder reference, the subdirectory is preserved. Both layouts are supported.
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
            // Hand the HTML directly to WKWebView instead of letting it read a file:// path in the bundle.
            // On a real device WebContent fails to obtain a sandbox extension for the app bundle; still use the file URL
            // as baseURL so inline blob workers keep their original origin.
            let html = try String(contentsOf: url, encoding: .utf8)
            // Force WebGL and lock the UI to Chinese: the default WebGPU is unstable in iOS WKWebView.
            // The baseURL carries a query; the viewer reads these two switches from location.search.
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
        // Each reload invalidates the previous polling timer so an old page cannot light up the new page's buttons early.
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
            // HTML finishing loading does not mean it is viewable: wait for the page to report ready before removing the overlay and enabling the Close button.
            // Poll every 50ms, with a 30s cap as a fallback only.
            pollReady(generation: pollGeneration, attemptsLeft: 600)
        }

        private func pollReady(generation: Int, attemptsLeft: Int) {
            guard generation == pollGeneration else { return }
            if attemptsLeft <= 0 {
                // On polling timeout also release the overlay and buttons, so the user is not trapped on the page.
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
                        // Opening the viewing page always starts from the initial state: camera back at the start of its orbit,
                        // previous selected anchor cleared. Even if the page is reused, it never stays on the last close-up.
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

/// Wraps a loading indicator, a background-music toggle and a "Start Experience" button directly over the 3DGS viewing page.
/// The button's destination is decided by the caller: entering from the launch page goes straight to playing,
/// and entering from the fallback view also lands on playing, never leaving the user on the viewing layer.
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
                    // Opaque black background: the page is decoding Gaussian splats and rendering the first frame, which the user must not see.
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
                // Background-music toggle: appears together with the model and "Start Experience" button, in the same low-contrast style.
                // Placed at the bottom left to avoid the vertical navigation and hotspot text boxes on the right.
                // Music must start only here: rendering is resource-heavy, and playing audio during it causes visible stutter.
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
            // Title removed: light text on black sat over the head and covered the top section of the instrument body.
            // Close button fades in only after the model is drawn, so it does not draw attention during loading; kept as low-contrast outlined small text.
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
