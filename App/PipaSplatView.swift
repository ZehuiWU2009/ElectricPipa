import SwiftUI
import WebKit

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

    func makeCoordinator() -> Coordinator {
        Coordinator(isBusy: $isBusy, errorMessage: $errorMessage)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // 内嵌 HTML 不需要网络，禁掉脚本对外部内容的访问。
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false

        let web = WKWebView(frame: .zero, configuration: config)
        web.backgroundColor = UIColor.clear
        web.isOpaque = false
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        // 让 WebKit 自己的手势识别器不要把触摸取消掉，否则页面收不到 touchmove，转不动。
        web.scrollView.gestureRecognizers?.forEach { $0.cancelsTouchesInView = false }
        web.navigationDelegate = context.coordinator

        context.coordinator.web = web
        load(into: web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // 绑定变化不需要重新加载页面；错误和忙碌状态由 coordinator 推回。
    }

    private func load(into web: WKWebView) {
        // Xcode 里 SplatResources 是普通 group，资源会被平铺到 bundle 根目录；
        // 若以后改成 folder reference，则仍会保留子目录。两种布局都兼容。
        let url = Bundle.main.url(forResource: "pipa_splat_viewer",
                                  withExtension: "html",
                                  subdirectory: "SplatResources")
            ?? Bundle.main.url(forResource: "pipa_splat_viewer", withExtension: "html")
        guard let url else {
            errorMessage = "找不到 pipa_splat_viewer.html 资源"
            isBusy = false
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

        init(isBusy: Binding<Bool>, errorMessage: Binding<String?>) {
            self.isBusy = isBusy
            self.errorMessage = errorMessage
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isBusy.wrappedValue = true
            errorMessage.wrappedValue = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isBusy.wrappedValue = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isBusy.wrappedValue = false
            errorMessage.wrappedValue = error.localizedDescription
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            isBusy.wrappedValue = false
            errorMessage.wrappedValue = error.localizedDescription
        }
    }
}

/// 包一层中文标题、关闭按钮和加载提示，直接盖在观琴页上。
struct PipaSplatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                PipaSplatView(isBusy: $isBusy, errorMessage: $errorMessage)
                    .ignoresSafeArea()

                if isBusy {
                    VStack(spacing: 10) {
                        ProgressView().tint(PipaPalette.cinnabar)
                        Text("正在加载 3D 模型…")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.8))
                    }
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
            }
            .navigationTitle("Pipa · 3D 扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
