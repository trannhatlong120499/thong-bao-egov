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

struct ReloadButton: View {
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

struct FileError: Error {
    var message: String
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
    private var waiting: CheckedContinuation<URL, Error>?
    private var turn = 0
    /// Lần chuyển trang kế tiếp là tệp do app xin tải, không mở trong trang.
    private var expectFile = false
    private static let script = Bundle.main.url(forResource: "reader", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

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

    /// Đang ở trang đăng nhập.
    var isAway: Bool {
        guard let url = main.url, let host = url.host, host != "example.invalid" else { return false }
        return host != EGov.host || url.path.hasPrefix(Reader.loginPath)
    }

    func evaluate(_ call: String) async -> String? {
        await withCheckedContinuation { continuation in
            main.evaluateJavaScript("(() => {\n\(Self.script)\nreturn \(call);\n})()", in: nil, in: .defaultClient) { result in
                continuation.resume(returning: (try? result.get()) as? String)
            }
        }
    }

    // MARK: Tải tệp cho trình đọc của app

    /// Bấm nút tải của tệp thứ `index`; nếu là PDF mà nút tải hỏng thì lấy từ trình xem PDF của trang.
    func downloadFile(_ index: Int, type: String) async throws -> URL {
        do {
            return try Self.checked(try await clickDownload(index), type: type)
        } catch {
            guard type == "pdf", let data = await pdfFromViewer(index), data.starts(with: Data("%PDF".utf8)) else { throw error }
            let target = try Self.newFile("van-ban.pdf")
            try data.write(to: target, options: .completeFileProtectionUntilFirstUserAuthentication)
            return target
        }
    }

    private func clickDownload(_ index: Int) async throws -> URL {
        // Mỗi lúc chỉ tải một tệp.
        while waiting != nil { try await Task.sleep(nanoseconds: 200_000_000) }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            expectFile = true
            turn += 1
            let mine = turn
            Task {
                guard await evaluate("String(downloadFile(\(index)))") == "true" else {
                    return finish(.failure(FileError(message: "Không thấy nút tải của tệp này trên eGov.")))
                }
                // Không có lượt tải nào bắt đầu, hoặc tải quá lâu.
                for second in 0..<90 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard waiting != nil, turn == mine else { return }
                    if second > 14, downloads.isEmpty { break }
                }
                finish(.failure(FileError(message: "eGov không trả về tệp.")))
            }
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        expectFile = false
        waiting?.resume(with: result)
        waiting = nil
    }

    /// Lấy PDF đang hiện trong trình xem pdf.js của trang (cùng nội dung người dùng nhìn thấy).
    private func pdfFromViewer(_ index: Int) async -> Data? {
        let js = """
        const item = document.querySelector('.file-list')?.querySelectorAll('.file-item')[index];
        if (!item) return '';
        const app = () => [...document.querySelectorAll('iframe')].map((f) => { try { return f.contentWindow.PDFViewerApplication; } catch { return null; } }).find((a) => a && a.pdfDocument);
        const wait = () => new Promise((r) => setTimeout(r, 500));
        const isOpen = (x) => x.classList.contains('is-active');
        // Lượt trước chưa mở xong thì không biết PDF sắp hiện là của tệp nào: thà báo lỗi còn hơn hiện nhầm.
        if (window.egovPending) return '';
        const current = [...item.parentElement.querySelectorAll('.file-item')].find(isOpen);
        const name = current && current.querySelector('.file-name-btn');
        // Trang đang tải dở một PDF khác thì đợi xong rồi mới chuyển tệp.
        if (current && current !== item && /\\.pdf/i.test(name.title + ' ' + name.textContent)) {
          for (let i = 0; i < 40 && !app(); i++) await wait();
          if (!app()) return '';
        }
        const before = app()?.pdfDocument, open = isOpen(item);
        if (!open) item.querySelector('.file-name-btn').click();
        window.egovPending = true;
        let last = null, same = 0;
        for (let i = 0; i < 40; i++) {
          await wait();
          const doc = app()?.pdfDocument;
          // Chỉ nhận khi trang đã chuyển sang đúng tệp này và PDF đứng yên 2 giây.
          if (!doc || !isOpen(item) || (!open && doc === before)) { last = null; continue; }
          same = doc === last ? same + 1 : 0;
          last = doc;
          if (same < 4) continue;
          window.egovPending = false;
          const bytes = await doc.getData();
          let text = '';
          for (let k = 0; k < bytes.length; k += 32768) text += String.fromCharCode.apply(null, bytes.subarray(k, k + 32768));
          return btoa(text);
        }
        return '';
        """
        return await withCheckedContinuation { continuation in
            // Biến của pdf.js chỉ thấy được trong vùng JS của trang.
            main.callAsyncJavaScript(js, arguments: ["index": index], in: nil, in: .page) { result in
                continuation.resume(returning: ((try? result.get()) as? String).flatMap { Data(base64Encoded: $0) })
            }
        }
    }

    private static func newFile(_ name: String) throws -> URL {
        let folder = filesFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return folder.appendingPathComponent(name)
    }

    /// Kiểm tra đúng là tệp chứ không phải trang báo lỗi, và đặt đuôi tệp để iOS chọn đúng trình đọc.
    static func checked(_ url: URL, type: String) throws -> URL {
        let handle = try FileHandle(forReadingFrom: url)
        let head = try handle.read(upToCount: 8) ?? Data()
        try handle.close()
        var type = type.isEmpty ? url.pathExtension.lowercased() : type
        if head.starts(with: Data("%PDF".utf8)) { type = "pdf" }
        let isText = ["txt", "csv", "xml", "html", "htm", "json", "svg"].contains(type)
        if head.isEmpty || (!isText && (head.first == UInt8(ascii: "<") || head.first == UInt8(ascii: "{"))) {
            throw FileError(message: "eGov trả về thông báo lỗi thay vì tệp.")
        }
        guard url.pathExtension.lowercased() != type, !type.isEmpty else { return url }
        let target = url.deletingPathExtension().appendingPathExtension(type)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: url, to: target)
        return target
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
        if expectFile, action.targetFrame?.isMainFrame != false {
            expectFile = false
            return .download
        }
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
        let name = (suggestedFilename as NSString).lastPathComponent
        guard let target = try? Self.newFile(name.isEmpty ? "tep" : name) else { return nil }
        destinations[ObjectIdentifier(download)] = target
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        let done = destinations[ObjectIdentifier(download)]
        ended(download)
        if waiting != nil, let done { finish(.success(done)) } else { file = done }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        ended(download)
        if waiting != nil { return finish(.failure(error)) }
        show("Không tải được tệp: \((error as NSError).webSummary)", cancel: false) { _ in }
    }

    private func ended(_ download: WKDownload) {
        destinations[ObjectIdentifier(download)] = nil
        downloads.removeAll { $0 === download }
        refresh()
    }
}
