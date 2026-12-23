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
    let onDone: () -> Void
    /// Đổi số để dựng lại khung web, tức là tải lại từ đầu.
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Tự nhập tài khoản, mật khẩu, captcha. Khi đã thấy trang chính của eGov, bấm Xong.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(8)
                Divider()
                LoginWebView { attempt += 1 }.id(attempt)
            }
            .navigationTitle("Đăng nhập eGov")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { attempt += 1 } label: { Label("Tải lại", systemImage: "arrow.clockwise") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { onDone(); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

private struct LoginWebView: UIViewRepresentable {
    let retry: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(retry: retry) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: SourceKind.meeting.url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let retry: () -> Void
        init(retry: @escaping () -> Void) { self.retry = retry }

        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
            -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            await ServerTrust.respond(to: challenge)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            ServerTrust.allows(action.request.url) ? .allow : .cancel
        }

        /// Liên kết mở cửa sổ mới thì mở ngay trong khung này.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            show(webView, message, cancel: false) { _ in completionHandler() }
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            show(webView, message, cancel: true, completionHandler)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let e = error as NSError
            guard e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled else { return }
            show(webView, "Không tải được trang: \(e.webSummary)", cancel: true, ok: "Thử lại") { [retry] again in
                if again { retry() }
            }
        }

        private func show(_ webView: WKWebView, _ message: String, cancel: Bool, ok: String = "Đồng ý",
                          _ done: @escaping (Bool) -> Void) {
            var top = webView.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            guard let top, !(top is UIAlertController), !top.isBeingDismissed else { return done(false) }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            if cancel { alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel) { _ in done(false) }) }
            alert.addAction(UIAlertAction(title: ok, style: .default) { _ in done(true) })
            top.present(alert, animated: true)
        }
    }
}
