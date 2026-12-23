import QuickLook
import SwiftUI
import WebKit

/// Chỗ đặt WebView đọc dữ liệu: có thật trong view hierarchy, nằm dưới giao diện chính.
struct ReaderHost: UIViewRepresentable {
    let reader: Reader

    final class Container: UIView {
        var reader: Reader?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { reader?.attach(to: self) }
        }
    }

    func makeUIView(context: Context) -> Container {
        let view = Container()
        view.reader = reader
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Container, context: Context) {}
}

/// Trang eGov để người dùng tự đăng nhập. App không can thiệp vào nội dung người dùng nhập.
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var web = WebPage(url: SourceKind.meeting.url)
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Tự nhập tài khoản, mật khẩu, captcha. Khi đã thấy trang chính của eGov, bấm Xong.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(8)
                Divider()
                WebPageView(page: web)
            }
            .navigationTitle("Đăng nhập eGov")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) { ReloadButton(page: web) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { onDone(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

struct DocumentPage: Hashable {
    var title: String
    var url: URL
}

/// Trang chi tiết của một văn bản do người dùng chạm mở. App không bấm gì trong trang.
struct DocumentScreen: View {
    @StateObject private var web: WebPage
    private let title: String

    init(page: DocumentPage) {
        title = page.title.isEmpty ? "Văn bản" : page.title
        _web = StateObject(wrappedValue: WebPage(url: page.url))
    }

    var body: some View {
        WebPageView(page: web)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if web.canGoBack {
                        Button { web.goBack() } label: { Label("Trang trước", systemImage: "arrow.uturn.backward") }
                    }
                    ReloadButton(page: web)
                }
            }
            .quickLookPreview($web.file)
            .onDisappear { if web.file == nil { WebPage.deleteFiles() } }
    }
}

private struct ReloadButton: View {
    @ObservedObject var page: WebPage
    var body: some View {
        if page.isLoading {
            ProgressView()
        } else {
            Button { page.start() } label: { Label("Tải lại", systemImage: "arrow.clockwise") }
        }
    }
}

struct WebPageView: UIViewRepresentable {
    let page: WebPage
    func makeUIView(context: Context) -> UIView { page.container }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Khung web cho người dùng tự xem: hỗ trợ cửa sổ mới, hộp thoại và tệp đính kèm.
@MainActor
final class WebPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    /// Tệp đính kèm chỉ nằm tạm ở đây, xoá khi rời trang và khi mở app.
    static let filesFolder = FileManager.default.temporaryDirectory.appendingPathComponent("files", isDirectory: true)

    let container = UIView()
    @Published private(set) var canGoBack = false
    @Published private(set) var isLoading = false
    @Published var file: URL?

    private let url: URL
    private let main: WKWebView
    private var popup: WKWebView?
    private var observers: [NSKeyValueObservation] = []
    private var destinations: [ObjectIdentifier: URL] = [:]
    private var downloads: [WKDownload] = []

    init(url: URL, autoStart: Bool = true) {
        self.url = url
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        main = WKWebView(frame: .zero, configuration: config)
        super.init()
        add(main)
        if autoStart { start() }
    }

    func start() {
        closePopup()
        main.load(URLRequest(url: url))
    }

    func loadForTest(_ html: String) {
        main.loadHTMLString(html, baseURL: URL(string: "https://example.invalid/"))
    }

    func goBack() {
        if let popup {
            if popup.canGoBack { popup.goBack() } else { closePopup() }
        } else {
            main.goBack()
        }
    }

    static func deleteFiles() {
        try? FileManager.default.removeItem(at: filesFolder)
    }

    private func add(_ view: WKWebView) {
        view.navigationDelegate = self
        view.uiDelegate = self
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
        observers.append(view.observe(\.canGoBack) { [weak self] _, _ in Task { @MainActor in self?.refresh() } })
        observers.append(view.observe(\.isLoading) { [weak self] _, _ in Task { @MainActor in self?.refresh() } })
    }

    private func refresh() {
        canGoBack = popup != nil || main.canGoBack
        isLoading = !downloads.isEmpty || (popup ?? main).isLoading
    }

    private func closePopup() {
        popup?.removeFromSuperview()
        popup = nil
        refresh()
    }

    // MARK: Trang

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await ServerTrust.respond(to: challenge)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard ServerTrust.allows(action.request.url) else { return .cancel }
        return action.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let attached = response.isForMainFrame && header.lowercased().hasPrefix("attachment")
        return attached || !response.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled else { return }
        show("Không tải được trang: \(e.webSummary)", cancel: true, ok: "Thử lại") { [weak self] again in
            if again { self?.start() }
        }
    }

    // MARK: Cửa sổ mới và hộp thoại của trang

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        closePopup()
        let view = WKWebView(frame: container.bounds, configuration: configuration)
        popup = view
        add(view)
        refresh()
        return view
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popup { closePopup() }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        await withCheckedContinuation { c in show(message, cancel: false) { _ in c.resume() } }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await withCheckedContinuation { c in show(message, cancel: true) { c.resume(returning: $0) } }
    }

    private func show(_ message: String, cancel: Bool, ok: String = "Đồng ý", _ done: @escaping (Bool) -> Void) {
        var top = container.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top, !(top is UIAlertController), !top.isBeingDismissed else { return done(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        if cancel { alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel) { _ in done(false) }) }
        alert.addAction(UIAlertAction(title: ok, style: .default) { _ in done(true) })
        top.present(alert, animated: true)
    }

    // MARK: Tệp đính kèm: tải tạm rồi mở bằng trình xem của iOS

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        began(download, in: webView)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        began(download, in: webView)
    }

    private func began(_ download: WKDownload, in webView: WKWebView) {
        download.delegate = self
        downloads.append(download)
        // Cửa sổ mới chỉ để tải tệp thì đang trống, đóng lại.
        if webView === popup, webView.backForwardList.currentItem == nil { closePopup() }
        refresh()
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let folder = Self.filesFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        } catch { return nil }
        let name = (suggestedFilename as NSString).lastPathComponent
        let target = folder.appendingPathComponent(name.isEmpty ? "tep" : name)
        destinations[ObjectIdentifier(download)] = target
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        file = destinations[ObjectIdentifier(download)]
        ended(download)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        ended(download)
        show("Không tải được tệp: \((error as NSError).webSummary)", cancel: false) { _ in }
    }

    private func ended(_ download: WKDownload) {
        destinations[ObjectIdentifier(download)] = nil
        downloads.removeAll { $0 === download }
        refresh()
    }
}
