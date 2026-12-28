import UIKit

/// Trang chi tiết bịa, chỉ dùng để kiểm thử và chụp ảnh giao diện trong bản DEBUG.
enum Demo {
    #if DEBUG
    /// Tham số chạy "-doc 0|1|2" chọn tệp mở sẵn.
    @MainActor static var detailHTML: String? {
        ProcessInfo.processInfo.arguments.contains("-doc") ? html : nil
    }

    static var showInfo: Bool { openFile == 9 }
    static var showStatus: Bool { ProcessInfo.processInfo.arguments.contains("-status") }
    static var showShort: Bool { ProcessInfo.processInfo.arguments.contains("-short") }
    static var showLoading: Bool { ProcessInfo.processInfo.arguments.contains("-loading") }
    static var showFull: Bool { ProcessInfo.processInfo.arguments.contains("-full") }

    static var openFile: Int? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-doc"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }

    @MainActor static var html: String {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for n in 1...3 {
                c.beginPage()
                let text = "VĂN BẢN MẪU - TRANG \(n)\n\n" + String(repeating: "Nội dung bịa để thử trình đọc của app. ", count: 40)
                text.draw(in: page.insetBy(dx: 60, dy: 60), withAttributes: [.font: UIFont(name: "TimesNewRomanPSMT", size: 15)!])
            }
        }.base64EncodedString()
        let files = [("van-ban-mau.pdf", pdf), ("phu-luc-mau.docx", docx), ("bieu-mau.xlsx", xlsx), ("loi.pdf", Data("<html>loi</html>".utf8).base64EncodedString())]
        let rows = files.map { name, data in
            "<div class='file-item'><button class='file-name-btn' title='2030/01/\(name)'><span class='file-name-text'>\(name)</span></button><div class='file-actions'><a class='download-icon' data-b='\(data)'>t</a></div></div>"
        }.joined()
        return """
        <div class="card-body"><h5>CHI TIẾT VĂN BẢN</h5><table><tbody>
        <tr><th>Trích yếu:</th><td>V/v dữ liệu mẫu để kiểm tra giao diện</td></tr><tr><th>Số ký hiệu:</th><td>01/VD-TEST</td></tr>
        <tr><th>Tệp:</th><td><div class="file-list">\(rows)</div></td></tr>
        <tr><th>Người ký:</th><td>Người Ký Mẫu</td></tr><tr><th>Số đến:</th><td>15</td></tr><tr><th>Bút phê:</th><td> </td></tr>
        </tbody></table></div>
        <script>document.querySelectorAll('a').forEach((a) => a.href = URL.createObjectURL(new Blob([Uint8Array.from(atob(a.dataset.b), (c) => c.charCodeAt(0))])))</script>
        """
    }

    private static let docx = "UEsDBBQAAAAIAOdMnF15bjPX7AAAAK0BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbH2Qy07DMBBFf8XyFsUOLBBCcbrgsQQW5QMse5JYtWcsjxvSv0dpSxeosL6Pc3W7zZKimKFwIDTyVrVSADryAUcjP7evzYMUXC16GwnByAOw3PTd9pCBxZIispFTrflRa3YTJMuKMuCS4kAl2cqKyqizdTs7gr5r23vtCCtgberaIfvuGQa7j1W8LBXwtKNAZCmeTsaVZaTNOQZnayDUM/pflOZMUAXi0cNTyHyzpCj1VcKq/A04595nKCV4EB+21DebwEj9RcVrT26fAKv6v+bKThqG4OCSX9tyIQfMAccU1UVJNuDPfn28u/8GUEsDBBQAAAAIAOdMnF2b/TfqsQAAACkBAAALAAAAX3JlbHMvLnJlbHONz8FqwzAQBNBfEXuv5eQQQrDsSwjkWtwPENLaFpV2hVZNnb/PJYc49NDrMLxhumFNUd2wSGAysGtaUEiOfaDZwNd4+TiCkmrJ28iEBu4oMPTdJ0ZbA5MsIYtaUyQxsNSaT1qLWzBZaTgjrSlOXJKt0nCZdbbu286o92170OXVgK2prt5AufodqPGe8T82T1NweGb3k5DqHxNvDVCjLTNWA79cvPbPuFlTBN13enOxfwBQSwMEFAAAAAgA50ycXWvXv5vGAAAA9AAAABEAAAB3b3JkL2RvY3VtZW50LnhtbEXOMU7EMBAF0KtY7okDBUJRku04wSJqY5skkmfGmvGSbE1BRcE5gAuQEi6SmyCHguZ9aaT/Ne1hgaieAstE2OnLqtYqoCM/4dDpu+PtxY1Wki16GwlDp89B9KFv58aTO0HArBaIKM3c6THn1BgjbgxgpaIUcIH4SAw2S0U8mJnYJyYXRCYcIJqrur42YCfUZfKB/LlkKnAh98dtfUnqntgr2L7eT+rnbVufVR639VNl/v7AcT+9uqo1pVDk3bT7N2r+H+5/AVBLAQIUABQAAAAIAOdMnF15bjPX7AAAAK0BAAATAAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQAFAAAAAgA50ycXZv9N+qxAAAAKQEAAAsAAAAAAAAAAAAAAIABHQEAAF9yZWxzLy5yZWxzUEsBAhQAFAAAAAgA50ycXWvXv5vGAAAA9AAAABEAAAAAAAAAAAAAAIAB9wEAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAADAAMAuQAAAOwCAAAAAA=="
    private static let xlsx = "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"
    #else
    static let detailHTML: String? = nil
    static let showInfo = false
    static let showFull = false
    static let showStatus = false
    #endif
}
