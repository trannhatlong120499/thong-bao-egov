import UIKit
import WebKit

enum ReadError: LocalizedError {
    case needLogin
    case timeout(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .needLogin: return "Phiên đăng nhập đã hết"
        case .timeout(let s): return "Quá \(s) giây chưa đọc xong, giữ dữ liệu cũ"
        case .network(let m): return "Không tải được trang: \(m)"
        }
    }
}

extension NSError {
    /// Mô tả lỗi tải trang kèm tên máy chủ và mã lỗi để tìm nguyên nhân.
    /// Chỉ lấy tên máy chủ, không lấy địa chỉ đầy đủ vì có thể chứa mã đăng nhập.
    @MainActor var webSummary: String {
        var codes: [String] = []
        var next: NSError? = self
        while let e = next, codes.count < 4 {
            let tls = (e.userInfo["_kCFStreamErrorCodeKey"] as? NSNumber).map { "/\($0)" } ?? ""
            let code = "\(e.code)\(tls)"
            if codes.last != code { codes.append(code) }
            next = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let host = (userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host ?? "không rõ"
        let detail = ServerTrust.problems[host].map { "\nChứng chỉ: \($0)" } ?? ""
        return "\(localizedDescription)\nMáy chủ: \(host)\nMã lỗi: \(codes.joined(separator: " > "))\(detail)\niOS \(UIDevice.current.systemVersion)"
    }
}

/// Mở trang trong WKWebView ẩn và đọc nội dung đang hiển thị bằng reader.js.
/// Không đọc cookie/token, không mở hay xử lý văn bản.
@MainActor
final class Reader: NSObject, WKNavigationDelegate {
    static let pageSize = CGSize(width: 1280, height: 900)
    static let loginPath = "/account/login"

    private static let noFocus = """
    HTMLElement.prototype.focus = function () {};
    document.addEventListener('focusin', (e) => { if (e.target.blur) e.target.blur(); }, true);
    """

    let webView: WKWebView
    private let script: String
    private var fallbackWindow: UIWindow?
    private var expected: WKNavigation?
    private var committed = false
    private(set) var failure: ReadError?
    /// Các dòng của trang vừa đọc, để biết trang sau đã thật sự hiện ra.
    private var shown: [Item] = []
    /// Tổng số văn bản eGov ghi ở trang vừa đọc bằng `read`.
    private(set) var total: Int?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        // Bấm ô chọn số dòng thì eGov đặt con trỏ vào ô nhập của nó, làm bàn phím bật lên dù trang đang ẩn.
        config.userContentController.addUserScript(WKUserScript(source: Reader.noFocus, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // Khung rộng như máy tính để trang hiện đủ cột.
        webView = WKWebView(frame: CGRect(origin: .zero, size: Reader.pageSize), configuration: config)
        script = Bundle.main.url(forResource: "reader", withExtension: "js")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        super.init()
        webView.navigationDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
    }

    /// Đọc một danh sách. `load` chỉ được thay khi kiểm thử.
    func read(_ kind: SourceKind, limit: TimeInterval = 45,
              load: ((WKWebView) -> WKNavigation?)? = nil) async throws -> [Item] {
        try await open(kind.url, load)
        let result: ReadResult = try await poll("\(kind.jsFunction)(\"\(kind.path)\")", limit: limit, every: 0.5) {
            // Bảng trống có thể chỉ là chưa tải xong, nên chờ lâu hơn (8 giây).
            $0.items.map { $0.isEmpty ? 16 : 3 }
        }
        total = result.total
        return result.items ?? []
    }

    // MARK: Xem toàn bộ, từng trang một

    func firstPage(_ kind: SourceKind, load: ((WKWebView) -> WKNavigation?)? = nil) async throws -> PageResult {
        try await open(kind.url, load)
        let page: PageResult = try await poll("readPage(\"\(kind.path)\")", limit: 45) { $0.items.map { $0.isEmpty ? 8 : 2 } }
        // Nhiều dòng mỗi trang thì tải hết danh sách nhanh hơn hẳn.
        let count = page.items?.count ?? 0
        guard page.hasNext == true, await growPage(kind) else { return remember(page) }
        do {
            return remember(try await afterChange(kind) { ($0.items?.count ?? 0) > count })
        } catch ReadError.timeout {
            return remember(try await afterChange(kind))
        }
    }

    /// Trả về true nếu vừa đổi số dòng mỗi trang.
    private func growPage(_ kind: SourceKind) async -> Bool {
        for _ in 0..<8 {
            switch await evaluate(wrap("growPage(\"\(kind.path)\")")) {
            case "\"done\"": return true
            case "\"same\"": return false
            default: try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
        return false
    }

    private func remember(_ page: PageResult) -> PageResult {
        shown = page.items ?? []
        return page
    }

    /// eGov đợi 1,5 giây sau thao tác cuối rồi mới tải lại bảng.
    private func afterChange(_ kind: SourceKind, _ ok: @escaping (PageResult) -> Bool = { _ in true }) async throws -> PageResult {
        try await Task.sleep(nanoseconds: 2_200_000_000)
        return try await poll("readPage(\"\(kind.path)\")", limit: 30, every: 0.5) { $0.page == 1 && ok($0) ? 3 : nil }
    }

    func nextPage(_ kind: SourceKind, after page: Int) async throws -> PageResult {
        try await ensureInWindow()
        failure = nil
        _ = await evaluate(wrap("goNextPage(\"\(kind.path)\", \(page))"))
        // Số trang đổi trước khi dữ liệu về, nên phải chờ cả các dòng đổi.
        let before = shown
        return remember(try await poll("readPage(\"\(kind.path)\")", limit: 30, every: 0.25) {
            $0.page == page + 1 && $0.items?.isEmpty == false && $0.items != before ? 2 : nil
        })
    }

    func search(_ kind: SourceKind, term: String, field: SearchField = .all) async throws -> PageResult {
        try await ensureInWindow()
        failure = nil
        let text = String(decoding: try JSONEncoder().encode(term), as: UTF8.self)
        let how = await evaluate(wrap("searchDocs(\"\(kind.path)\", \(text), \"\(field.column(kind))\")"))
        let result = try await afterChange(kind)
        let items = result.items ?? []
        // Máy chủ bỏ qua ô lọc theo cột thì dùng ô tìm nhanh. Văn bản mật đã ẩn trích yếu nên không so được.
        guard how == "\"column\"", !term.isEmpty, !items.isEmpty,
              !items.contains(where: { $0.secret || $0.matches(term, field: field) }) else { return remember(result) }
        _ = await evaluate(wrap("searchDocs(\"\(kind.path)\", \(text), \"\")"))
        return remember(try await afterChange(kind))
    }

    private func open(_ url: URL, _ load: ((WKWebView) -> WKNavigation?)?) async throws {
        try await ensureInWindow()
        webView.stopLoading()
        failure = nil
        committed = false
        expected = load.map { $0(webView) } ?? webView.load(URLRequest(url: url))
    }

    private func wrap(_ call: String) -> String {
        "(() => {\n\(script)\nreturn JSON.stringify(\(call));\n})()"
    }

    /// Hỏi lại đều đặn tới khi kết quả giống nhau đủ số lần. `need` trả về nil nếu chưa dùng được.
    private func poll<T: PageReply>(_ call: String, limit: TimeInterval, every interval: Double = 1,
                                    need: (T) -> Int?) async throws -> T {
        let js = wrap(call)
        let deadline = Date().addingTimeInterval(limit)
        var last: String?
        var same = 0
        var away = 0.0

        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            if let failure { throw failure }
            // Trang cũ còn hiện cho tới khi trang mới bắt đầu thay thế: không đọc nhầm nó.
            guard committed else { continue }
            if isAway {
                away += interval
                if away > 10 { throw ReadError.needLogin }
                last = nil
                continue
            }
            away = 0
            guard let text = await evaluate(js),
                  let result = try? JSONDecoder().decode(T.self, from: Data(text.utf8)),
                  result.ready, let times = need(result)
            else { last = nil; continue }
            same = text == last ? same + 1 : 1
            last = text
            if same >= times { return result }
        }
        throw ReadError.timeout(Int(limit))
    }

    func unload() {
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    /// Đang ở trang đăng nhập: tên miền khác, hoặc trang chuyển tiếp /account/login của eGov.
    private var isAway: Bool {
        guard let url = webView.url, let host = url.host else { return false }
        return host != EGov.host || url.path.hasPrefix(Reader.loginPath)
    }

    private func evaluate(_ js: String) async -> String? {
        await withCheckedContinuation { continuation in
            var done = false
            func finish(_ value: String?) {
                guard !done else { return }
                done = true
                continuation.resume(returning: value)
            }
            // Vùng JS riêng của app: cùng thấy nội dung trang nhưng tách khỏi mã của trang.
            webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                finish((try? result.get()) as? String)
            }
            // Tiến trình web có thể bị iOS đóng băng và không trả lời.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { finish(nil) }
        }
    }

    // MARK: Giữ WebView trong view hierarchy

    /// Khi iOS mở app ở nền có thể chưa có giao diện, nên tự tạo cửa sổ để chứa WebView.
    private func ensureInWindow() async throws {
        if webView.window != nil { return }
        try await Task.sleep(nanoseconds: 500_000_000)
        if webView.window != nil { return }
        let frame = CGRect(origin: .zero, size: Reader.pageSize)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue - 1)
        window.isUserInteractionEnabled = false
        window.rootViewController = UIViewController()
        window.isHidden = false
        window.addSubview(webView)
        fallbackWindow = window
    }

    func attach(to container: UIView) {
        guard webView.superview !== container else { return }
        container.addSubview(webView)
        webView.frame = CGRect(origin: .zero, size: Reader.pageSize)
        fallbackWindow?.isHidden = true
        fallbackWindow = nil
    }

    // MARK: WKNavigationDelegate 

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await ServerTrust.respond(to: challenge)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        ServerTrust.allows(action.request.url) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navigation === expected { committed = true }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        // Bị thay bằng lượt chuyển trang khác thì không phải lỗi.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return }
        failure = .network(e.webSummary)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = .network("trình duyệt nhúng bị iOS đóng")
    }
}
