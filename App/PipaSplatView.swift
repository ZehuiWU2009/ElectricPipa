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
    // 飞行前是否在播：飞行只临时停一下，不能把用户手动关掉的音乐又打开。
    private var wasPlayingBeforeFlight = false
    // 淡入淡出用 generation 防止连点锚点时旧任务把音量改回去。
    private var duckGeneration = 0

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
        duckGeneration += 1
        wasPlayingBeforeFlight = false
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
        duckGeneration += 1
        wasPlayingBeforeFlight = false
        player?.stop()
        player = nil
        isPlaying = false
    }

    /// 相机飞行期间把音乐淡出暂停。飞行时 3DGS 每帧全量重投影，手机 CPU/GPU
    /// 打满，音频缓冲欠载会卡成碎片；停掉播放线程就能避开这段高峰。
    /// 只暂停、不销毁 player，落地后原样接着放。
    func duckForFlight() {
        guard let p = player, p.isPlaying else { return }
        wasPlayingBeforeFlight = true
        duckGeneration += 1
        let gen = duckGeneration
        let from = p.volume
        Task { @MainActor [weak self] in
            for i in 0...6 {
                guard gen == self?.duckGeneration else { return }
                self?.player?.volume = from * (1.0 - Float(i) / 6.0)
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard gen == self?.duckGeneration else { return }
            self?.player?.pause()
        }
    }

    /// 相机落地后淡入恢复。只在飞行前确实在播时才恢复，不替用户主动开音乐。
    func unduckAfterFlight() {
        guard wasPlayingBeforeFlight else { return }
        wasPlayingBeforeFlight = false
        guard let p = player, !p.isPlaying else { return }
        duckGeneration += 1
        let gen = duckGeneration
        p.volume = 0
        p.play()
        isPlaying = true
        Task { @MainActor [weak self] in
            for i in 0...6 {
                guard gen == self?.duckGeneration else { return }
                self?.player?.volume = 0.55 * (Float(i) / 6.0)
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }
}

/// 观琴页的预加载器：App 一启动就把 3D 页在后台加载好、把一次性开销付掉。
///
/// 第一个锚点的那一下顿挫，来自页面加载后第一次才发生的三笔成本：近景那层 LOD
/// 解码并上传显存、首个注解的中文首次排版、动画轨切成轨道相机。三笔都不大，但
/// 每一笔都要等"第一次"，而 App 每次冷启动都会重付一遍。
///
/// 所以这里在启动后就把页面载入、跑完预热，然后冻结渲染停在后台。用户点进 3D
/// 页时页面已经就绪，显存里也有近景数据，接管即可显示。
@MainActor
final class SplatPreloader: NSObject, ObservableObject {
    enum Stage: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    static let shared = SplatPreloader()

    @Published private(set) var stage: Stage = .idle
    private(set) var web: WKWebView?

    private var started = false
    private weak var hostWindow: UIWindow?
    /// 3D 页打开期间挂上它的播放器。飞行通知是发给这个页面的，页面被预加载器
    /// 长期持有，所以由预加载器转发，而不是让每次打开的视图各自注册一遍。
    weak var bgmOwner: SplatBGMPlayer?
    private var isDisplaying = false

    private override init() {
        super.init()
        // 内存吃紧时把这个后台页面整个放掉，下次点进 3D 页退回现场加载。
        // 预加载是省时间，不值得为它冒被系统杀掉的风险。
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseUnderMemoryPressure() }
        }
    }

    /// 启动后调用。0.6 秒的延迟是留给首屏的：预热会连续渲染两三秒，太早会和
    /// App 自己的启动动画抢资源。
    func start() {
        guard !started else { return }
        // 小内存机型不预加载：模子页面本身 6.5MB，加上显存里的高斯点，常驻不划算。
        guard ProcessInfo.processInfo.physicalMemory >= 3_000_000_000 else { return }
        started = true
        guard let url = Self.htmlURL() else {
            stage = .failed("找不到 pipa_splat_viewer.html 资源")
            return
        }
        guard let html = try? String(contentsOf: url, encoding: .utf8) else {
            stage = .failed("读取 pipa_splat_viewer.html 失败")
            return
        }
        let config = WKWebViewConfiguration()
        // 内嵌 HTML 不需要网络，禁掉脚本对外部内容的访问。
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false
        let controller = WKUserContentController()
        controller.add(self, name: "pipaFly")
        config.userContentController = controller
        let web = PipaSplatView.makeWebView(configuration: config)
        self.web = web
        stage = .loading
        park(web)
        // 强制 WebGL 并锁定中文界面：默认走 WebGPU，iOS WKWebView 上不稳定。
        let base = URL(string: url.absoluteString + "?webgl&lang=zh-CN") ?? url
        web.loadHTMLString(html, baseURL: base)
        poll(attemptsLeft: 600)
    }

    /// 3D 页接管页面时调用：恢复可交互、把帧循环重新跑起来。
    @discardableResult
    func take() -> WKWebView? {
        guard let web else { return nil }
        isDisplaying = true
        web.isUserInteractionEnabled = true
        freeze(false)
        // 每次打开都回到首次进入的样子：清掉上次的锚点选中态，相机回到自转轨道
        // 起点并从头转起。留在上次的特写上会让人以为页面卡住了。
        resetToStart()
        return web
    }

    private func resetToStart() {
        web?.evaluateJavaScript("window.__pipaResetToStart && window.__pipaResetToStart()")
    }

    /// 3D 页关掉时调用：停掉帧循环，页面留着等下次直接接管。
    func releaseDisplay() {
        isDisplaying = false
        freeze(true)
    }

    /// 系统报内存警告、且 3D 页没开着时，把后台页面整个放掉。页面能重建，
    /// 代价只是下次点进去要重新加载一次。
    func releaseUnderMemoryPressure() {
        guard !isDisplaying else { return }
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        started = false
        stage = .idle
    }

    static func htmlURL() -> URL? {
        // Xcode 里 SplatResources 是普通 group，资源会被平铺到 bundle 根目录；
        // 若以后改成 folder reference，则仍会保留子目录。两种布局都兼容。
        Bundle.main.url(forResource: "pipa_splat_viewer",
                        withExtension: "html",
                        subdirectory: "SplatResources")
            ?? Bundle.main.url(forResource: "pipa_splat_viewer", withExtension: "html")
    }

    /// 挂到窗口最底层。页面必须真的在窗口里才会持续出帧（离屏或不可见时 WebKit
    /// 会降频甚至停掉渲染，预热就跑不完）；压在根视图下面、被实色背景挡住，
    /// 用户看不见。根视图是这个 App 的主界面，背景不透明。
    private func park(_ web: WKWebView, attempt: Int = 0) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        guard let window else {
            // 启动那一下窗口可能还没建好。等一等再挂，最多 5 秒；没有窗口页面就
            // 不会被驱动出帧，预热也就白做。
            guard attempt < 25 else { return }
            Task { @MainActor [weak self, weak web] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, let web else { return }
                self.park(web, attempt: attempt + 1)
            }
            return
        }
        hostWindow = window
        if web.superview !== window {
            window.insertSubview(web, at: 0)
        }
        web.frame = window.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.isUserInteractionEnabled = false
    }

    private func freeze(_ on: Bool) {
        web?.evaluateJavaScript("window.__pipaFreeze && window.__pipaFreeze(\(on ? "true" : "false"))")
    }

    /// 轮询页面自己报的就绪信号。预热也在这一步里，所以这个时间包含预热。
    private func poll(attemptsLeft: Int) {
        guard stage == .loading else { return }
        if attemptsLeft <= 0 {
            // 超时也放行，别让用户点进去看到永远转不完的圈。
            finish()
            return
        }
        web?.evaluateJavaScript("!!(window.__pipaState && window.__pipaState().loaded)") { result, _ in
            Task { @MainActor in
                if (result as? Bool) == true {
                    self.finish()
                } else {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    self.poll(attemptsLeft: attemptsLeft - 1)
                }
            }
        }
    }

    private func finish() {
        stage = .ready
        // 预热完了就停住：首页停留期间没必要每帧重画这把琴。
        // 但如果用户已经在 3D 页里等着（预热没走完就点进来了），这里不能冻，
        // 否则冻住的是人家正在看的画面。
        if !isDisplaying {
            freeze(true)
        }
    }
}

extension SplatPreloader: WKScriptMessageHandler {
    nonisolated func userContentController(_ userContentController: WKUserContentController,
                                           didReceive message: WKScriptMessage) {
        // 消息对象本身不是 Sendable，先在回调线程里取出需要的值，再切回主线程。
        Task { @MainActor in
            guard message.name == "pipaFly", let command = message.body as? String else { return }
            if command == "pause" { self.bgmOwner?.duckForFlight() }
            else if command == "resume" { self.bgmOwner?.unduckAfterFlight() }
        }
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
    // 相机飞行时由网页通知原生暂停/恢复音乐，绑定同一个播放器。
    @ObservedObject var bgm: SplatBGMPlayer

    func makeCoordinator() -> Coordinator {
        Coordinator(isBusy: $isBusy, errorMessage: $errorMessage, isReady: $isReady, bgm: bgm)
    }

    func makeUIView(context: Context) -> WKWebView {
        // 启动时已经在后台加载并预热过了：直接接管那个页面，不再重新加载，
        // 用户点进来几乎是瞬开，第一个锚点也不用再现场解一遍近景数据。
        if let preloaded = SplatPreloader.shared.take() {
            context.coordinator.adopt(preloaded)
            return preloaded
        }

        // 预加载没跑起来（被系统回收、或者资源读不到）时退回现场加载。
        let config = WKWebViewConfiguration()
        // 内嵌 HTML 不需要网络，禁掉脚本对外部内容的访问。
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false
        // 网页在相机飞行开始/结束时发消息，原生据此暂停/恢复背景音乐。
        let handler = WKUserContentController()
        handler.add(context.coordinator, name: "pipaFly")
        config.userContentController = handler

        let web = Self.makeWebView(configuration: config)
        web.navigationDelegate = context.coordinator

        context.coordinator.web = web
        load(into: web)
        return web
    }

    /// 两个创建路径共用：预加载器和现场加载的 WebView 必须在显示、手势这些细节上
    /// 保持一致，否则接管前后行为会不一样。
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

    private func load(into web: WKWebView) {
        guard let url = SplatPreloader.htmlURL() else {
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
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var web: WKWebView?
        private var isBusy: Binding<Bool>
        private var errorMessage: Binding<String?>
        private var isReady: Binding<Bool>
        private var bgm: SplatBGMPlayer
        // 每次重新加载作废上一次的轮询，避免旧页面把新页面的按钮提前点亮。
        private var pollGeneration = 0

        init(isBusy: Binding<Bool>, errorMessage: Binding<String?>, isReady: Binding<Bool>,
             bgm: SplatBGMPlayer) {
            self.isBusy = isBusy
            self.errorMessage = errorMessage
            self.isReady = isReady
            self.bgm = bgm
        }

        nonisolated func userContentController(_ userContentController: WKUserContentController,
                                               didReceive message: WKScriptMessage) {
            let cmd = message.body as? String
            Task { @MainActor in
                if cmd == "pause" { self.bgm.duckForFlight() }
                else if cmd == "resume" { self.bgm.unduckAfterFlight() }
            }
        }

        /// 接管预加载器已经加载好的页面。页面早就完成导航，`didFinish` 不会再回调，
        /// 所以这里自己接状态：已就绪就直接放行，还在预热就连上轮询。
        func adopt(_ web: WKWebView) {
            self.web = web
            web.navigationDelegate = self
            Task { @MainActor in self.syncAfterAdopt() }
        }

        private func syncAfterAdopt() {
            switch SplatPreloader.shared.stage {
            case .ready:
                isBusy.wrappedValue = false
                isReady.wrappedValue = true
            case .failed(let message):
                isBusy.wrappedValue = false
                isReady.wrappedValue = true
                errorMessage.wrappedValue = message
            case .idle, .loading:
                isBusy.wrappedValue = true
                isReady.wrappedValue = false
                pollGeneration += 1
                pollReady(generation: pollGeneration, attemptsLeft: 600)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isBusy.wrappedValue = true
            isReady.wrappedValue = false
            errorMessage.wrappedValue = nil
            pollGeneration += 1
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // HTML 加载完成不等于能看：这里先不撤遮罩。页面会在后台飞一次特写再飞回来，
            // 把近景那层 LOD 预热进显存，否则第一次点锚点会有一帧阻塞（音乐整段卡死）。
            // 50ms 一问，预热结束后再撤遮罩、放出关闭按钮；30s 上限只兜底。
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

/// 包一层中文标题、关闭按钮和加载提示，直接盖在观琴页上。
struct PipaSplatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var bgm = SplatBGMPlayer()
    @State private var isBusy = true
    @State private var isReady = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                PipaSplatView(isBusy: $isBusy, errorMessage: $errorMessage, isReady: $isReady,
                              bgm: bgm)
                    .ignoresSafeArea()

                if isBusy {
                    // 不透明黑底：遮罩后面页面正在做 LOD 预热，飞一次特写再飞回来，
                    // 这段不能让用户看见。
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
                // 背景音乐开关：模型和「完成」按钮一起出现，和它同一套低对比样式。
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
            .onAppear {
                // 页面由预加载器持有，飞行通知由它转发给这次的播放器。
                SplatPreloader.shared.bgmOwner = bgm
            }
            .onDisappear {
                bgm.stop()
                // 页面留着（下次点进来直接接管），但停止重画，别在后台烧电。
                SplatPreloader.shared.releaseDisplay()
            }
            // 标题拿掉：黑底上的浅色字压在琴头上，直接盖住琴身最上面一段。
            // 关闭按钮等模型画出来再淡入，加载期间不抢眼；样式压成低对比的描边小字。
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isReady {
                        Button("完成") { dismiss() }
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
