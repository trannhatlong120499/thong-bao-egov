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

    /// Lý do iOS không tin chứng chỉ, theo tên máy chủ; chỉ để hiện trong thông báo lỗi.
    @MainActor private(set) static var problems: [String: String] = [:]

    static func respond(to challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let original = space.serverTrust
        else { return (.performDefaultHandling, nil) }
        let chain = SecTrustCopyCertificateChain(original) as? [SecCertificate] ?? []

        // iOS tin sẵn thì để iOS tự xử lý như bình thường.
        guard let problem = await evaluate(chain, host: space.host) else {
            await record(nil, host: space.host)
            return (.performDefaultHandling, nil)
        }
        if space.host == host, let cross = crossCertificate {
            var completed: SecTrust?
            if await evaluate(chain + [cross], host: host, result: { completed = $0 }) == nil, let completed {
                await record(nil, host: host)
                return (.useCredential, URLCredential(trust: completed))
            }
        }
        await record(problem, host: space.host)
        return (.performDefaultHandling, nil)
    }

    @MainActor private static func record(_ problem: String?, host: String) { problems[host] = problem }

    /// Xác minh theo chuẩn SSL của iOS với các gốc của Apple. Trả về nil nếu đạt, ngược lại là lý do.
    private static func evaluate(_ chain: [SecCertificate], host: String,
                                 result: ((SecTrust) -> Void)? = nil) async -> String? {
        let outcome: (SecTrust?, String?) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var trust: SecTrust?
                let policy = SecPolicyCreateSSL(true, host as CFString)
                guard SecTrustCreateWithCertificates(chain as CFArray, policy, &trust) == errSecSuccess, let trust
                else { return continuation.resume(returning: (nil, "không đọc được chứng chỉ")) }
                var error: CFError?
                if SecTrustEvaluateWithError(trust, &error) { return continuation.resume(returning: (trust, nil)) }
                var parts: [String] = []
                var next = error.map { $0 as Error as NSError }
                while let e = next, parts.count < 3 {
                    parts.append("\(e.localizedDescription) (\(e.code))")
                    next = e.userInfo[NSUnderlyingErrorKey] as? NSError
                }
                continuation.resume(returning: (nil, parts.joined(separator: " > ")))
            }
        }
        if let trust = outcome.0 { result?(trust) }
        return outcome.1
    }

    /// Ngoại lệ ATS cho id.vnpthub.vn cũng cho phép http, nên app tự chặn mọi trang http.
    static func allows(_ url: URL?) -> Bool { url?.scheme?.lowercased() != "http" }
}
