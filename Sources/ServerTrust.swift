import Foundation
import Security

/// Máy chủ đăng nhập id.vnpthub.vn dùng gốc "Sectigo Root R46" mà iOS 17 trở xuống chưa có,
/// và không gửi kèm chứng chỉ nối về gốc cũ. App bổ sung đúng chứng chỉ nối đó (công khai, do
/// Sectigo phát hành) rồi để iOS xác minh đầy đủ: tên máy chủ, hạn dùng, chữ ký, gốc của Apple.
/// Không thêm gốc tin cậy mới và không bỏ qua lỗi chứng chỉ nào.
enum ServerTrust {
    /// Trùng với NSExceptionDomains trong project.yml.
    static let host = "id.vnpthub.vn"

    static let crossCertificate: SecCertificate? = Bundle.main
        .url(forResource: "SectigoR46-USERTrust", withExtension: "cer")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }

    static func respond(to challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == host,
              let original = space.serverTrust, let cross = crossCertificate,
              let chain = SecTrustCopyCertificateChain(original) as? [SecCertificate]
        else { return (.performDefaultHandling, nil) }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var trust: SecTrust?
                let policy = SecPolicyCreateSSL(true, host as CFString)
                guard SecTrustCreateWithCertificates((chain + [cross]) as CFArray, policy, &trust) == errSecSuccess,
                      let trust, SecTrustEvaluateWithError(trust, nil)
                else { return continuation.resume(returning: (.performDefaultHandling, nil)) }
                continuation.resume(returning: (.useCredential, URLCredential(trust: trust)))
            }
        }
    }

    /// Ngoại lệ ATS cho id.vnpthub.vn cũng cho phép http, nên app tự chặn mọi trang http.
    static func allows(_ url: URL?) -> Bool { url?.scheme?.lowercased() != "http" }
}
