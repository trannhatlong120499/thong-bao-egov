import WebKit
import XCTest
@testable import EGovNotify

/// Chạy reader.js thật trong WKWebView thật, trên trang HTML bịa (không kết nối tới eGov).
@MainActor
final class ReaderTests: XCTestCase {
    private func read(_ kind: SourceKind, _ html: String, at url: String? = nil, limit: TimeInterval = 20) async throws -> [Item] {
        try await Reader().read(kind, limit: limit) {
            $0.loadHTMLString(html, baseURL: URL(string: url ?? kind.url.absoluteString))
        }
    }

    private func table(_ rows: String) -> String {
        "<table><thead><tr><th>Số ký hiệu</th><th>Trích yếu</th><th>Độ mật</th><th>Ngày ban hành</th></tr></thead><tbody>\(rows)</tbody></table>"
    }

    func testDocsWithSecretAndQuery() async throws {
        let items = try await read(.docOut, table("""
        <tr><td>01/VD</td><td>Nội dung mẫu</td><td>Thường</td><td>01/01/2030</td></tr>
        <tr><td>02/VD</td><td>KHONG DUOC LO</td><td>Mật</td><td>01/01/2030</td></tr>
        """))
        XCTAssertEqual(items.map(\.no), ["01/VD", "02/VD"])
        XCTAssertEqual(items[0].title, "Nội dung mẫu")
        XCTAssertTrue(items[1].secret)
        XCTAssertFalse(items[1].title.contains("KHONG"))
    }

    func testEmptyTableWaitsForLateRows() async throws {
        let late = "<script>setTimeout(() => { document.querySelector('tbody').innerHTML = '<tr><td>03/VD</td><td>Tải chậm</td><td></td><td></td></tr>' }, 5000)</script>"
        let items = try await read(.docIn, table("") + late)
        XCTAssertEqual(items.map(\.no), ["03/VD"])
    }

    func testEmptyTableReturnsEmptyAfterEightReads() async throws {
        let start = Date()
        let items = try await read(.docIn, table(""))
        XCTAssertTrue(items.isEmpty)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 8)
    }

    func testScheduleSwitchesToWeek() async throws {
        let items = try await read(.meeting, """
        <app-schedule-user><ul><li class="nav-item" id="w"><a onclick="document.getElementById('w').classList.add('active-nav')">1 tuần</a></li></ul>
        <h5>Thứ Năm 3/1/2030</h5><ul><li class="event-list"><p>8:00 - 9:30</p><h6>Họp mẫu</h6><p>Người mẫu</p><p>Phòng mẫu</p></li></ul></app-schedule-user>
        """)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual([items[0].date, items[0].start, items[0].end], ["2030-01-03", "08:00", "09:30"])
        XCTAssertEqual([items[0].title, items[0].place], ["Họp mẫu", "Phòng mẫu"])
    }

    func testOtherDomainMeansLogin() async {
        await expectLogin(at: "https://sso.example.invalid/login")
    }

    func testEGovLoginPageMeansLogin() async {
        await expectLogin(at: EGov.base + "/account/login?returnUrl=x")
    }

    func testTimeout() async {
        do {
            _ = try await read(.docIn, "<p>chưa có bảng</p>", limit: 3)
            XCTFail("phải báo quá giờ")
        } catch ReadError.timeout { } catch { XCTFail("\(error)") }
    }

    private func expectLogin(at url: String) async {
        do {
            _ = try await read(.docIn, table(""), at: url)
            XCTFail("phải báo hết phiên")
        } catch ReadError.needLogin { } catch { XCTFail("\(error)") }
    }
}
