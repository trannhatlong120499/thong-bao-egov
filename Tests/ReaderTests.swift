import PDFKit
import QuickLook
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
        <tr><td>01/VD</td><td><a href="/document/xem-di-xem?documentId=7">Nội dung mẫu</a></td><td>Thường</td><td>01/01/2030</td></tr>
        <tr><td>02/VD</td><td>KHONG DUOC LO</td><td>Mật</td><td>01/01/2030</td></tr>
        """))
        XCTAssertEqual(items.map(\.no), ["01/VD", "02/VD"])
        XCTAssertEqual(items[0].title, "Nội dung mẫu")
        XCTAssertEqual(items[0].documentURL?.absoluteString, EGov.base + "/document/xem-di-xem?documentId=7")
        XCTAssertNil(items[1].documentURL)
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

    func testFullListSortsPagesAndSearches() async throws {
        // Mô phỏng bảng của eGov: văn bản chưa xem trước, đã xem sau (mỗi nhóm giảm dần theo ngày), tải trễ, đợi 1,5 giây rồi mới tìm hoặc sắp xếp.
        // Cột "Số ký hiệu" cố tình không lọc được để thử cách dự phòng.
        let html = """
        <div class="data-table-container"><input name="term"><div id="load"></div>
        <table><thead><tr><th>Số ký hiệu</th><th>Trích yếu</th><th>Ngày Nhận<div id="sort"><i class="fas fa-sort-amount-down sort-icon"></i></div></th><th>Trạng thái</th></tr>
        <tr><th><input id="fno"></th><th><input id="ftitle"></th><th><input></th><th><input></th></tr></thead><tbody id="rows"></tbody></table>
        <div id="sum"></div><ul class="pagination"><li id="cur" class="active"></li><li id="next"><a title="Trang sau">›</a></li></ul></div>
        <script>
        const $ = (s) => document.querySelector(s), all = [...Array(25)].map((_, i) => ({ no: 'VD' + (i + 1), title: 'Mẫu ' + (i % 5), day: i + 1, unread: i < 12 || i === 24 }));
        let page = 1, order = '', timer;
        function draw() {
          $('#cur').textContent = page; $('#load').className = 'table-loading-overlay';
          setTimeout(() => {
            const list = all.filter((x) => x.no.includes($('input').value) && x.title.includes($('#ftitle').value));
            if (order !== 'asc') list.reverse();
            if (!order) list.sort((a, b) => b.unread - a.unread);
            $('#rows').innerHTML = list.slice(page * 10 - 10, page * 10).map((x) => `<tr><td>${x.no}</td><td><a class="${x.unread ? 'fw-bold' : ''}" href="/document/xem-den-xem?documentId=${x.no}">${x.title}</a></td><td>${x.day}/1/2030</td><td>${x.unread ? 'Chưa xem' : 'Đã xem'}</td></tr>`).join('');
            $('#sum').textContent = ` Tổng số: ${list.length} bản ghi `;
            $('#next').classList.toggle('disabled', page * 10 >= list.length); $('#load').className = '';
          }, 600);
        }
        const later = () => { clearTimeout(timer); page = 1; timer = setTimeout(draw, 1500); };
        $('#next a').onclick = () => { page++; draw(); };
        document.querySelectorAll('input').forEach((i) => i.onkeyup = later);
        $('#sort').onclick = () => { order = order === 'asc' ? 'desc' : 'asc'; $('#sort i').className = 'fas fa-sort-amount-' + (order === 'asc' ? 'up' : 'down') + ' sort-icon active'; later(); };
        draw();
        </script>
        """
        let reader = Reader()
        let one = try await reader.firstPage(.docIn) { $0.loadHTMLString(html, baseURL: SourceKind.docIn.url) }
        XCTAssertEqual([one.items?.count, one.page, one.total], [10, 1, 25])
        XCTAssertEqual(one.items?.first?.no, "VD25")
        XCTAssertEqual(one.items?.map(\.unread).prefix(2), [true, false])
        XCTAssertEqual(one.items?.map(\.viewed).prefix(2), [false, true])
        XCTAssertEqual(one.items?[1].no, "VD24", "văn bản đã xem phải nằm đúng ngày")
        let two = try await reader.nextPage(.docIn, after: 1)
        XCTAssertEqual(two.items?.first?.no, "VD15")
        let three = try await reader.nextPage(.docIn, after: 2)
        XCTAssertEqual(three.items?.map(\.no), ["VD5", "VD4", "VD3", "VD2", "VD1"])
        XCTAssertEqual(three.hasNext, false)
        let title = try await reader.search(.docIn, term: "Mẫu 3", field: .title)
        XCTAssertEqual(title.items?.map(\.no), ["VD24", "VD19", "VD14", "VD9", "VD4"])
        let number = try await reader.search(.docIn, term: "VD7", field: .number)
        XCTAssertEqual(number.items?.map(\.no), ["VD7"])
        let cleared = try await reader.search(.docIn, term: "")
        XCTAssertEqual(cleared.total, 25)
    }

    func testAttachmentIsDownloadedForPreview() async throws {
        let page = WebPage(url: SourceKind.docOut.url, autoStart: false)
        page.loadForTest("<a id=a download='mau.txt'>x</a><script>a.href = URL.createObjectURL(new Blob(['xin chao'])); a.click()</script>")
        for _ in 0..<20 where page.file == nil { try await Task.sleep(nanoseconds: 500_000_000) }
        let file = try XCTUnwrap(page.file)
        XCTAssertEqual(file.lastPathComponent, "mau.txt")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "xin chao")
        WebPage.deleteFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testDetailPageAndFiles() async throws {
        let web = WebPage(url: SourceKind.docIn.url, autoStart: false)
        web.loadForTest(Demo.html)
        let model = DocumentModel(web: web)
        await model.load()
        XCTAssertEqual(model.detail?.fields?.map(\.name), ["Trích yếu", "Số ký hiệu", "Người ký", "Số đến"])
        XCTAssertEqual(model.detail?.files?.map(\.type), ["pdf", "docx", "xlsx", "pdf"])
        for (index, type) in ["pdf", "docx", "xlsx"].enumerated() {
            model.selected = index
            await model.openSelected()
            guard case .ready(let url)? = model.files[index] else { return XCTFail("không tải được \(type)") }
            XCTAssertEqual(url.pathExtension, type)
            XCTAssertEqual(url.lastPathComponent, model.detail?.files?[index].name)
            XCTAssertEqual(model.currentFile, url)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            if type == "pdf" { XCTAssertEqual(PDFDocument(url: url)?.pageCount, 3) } else {
                XCTAssertTrue(QLPreviewController.canPreview(url as NSURL))
            }
        }
        WebPage.deleteFiles()
    }

    /// Nút tải hỏng thì lấy từ trình xem PDF, và phải đúng tệp đã chọn.
    func testBrokenDownloadUsesTheRightPDFFromViewer() async throws {
        let item = "<div class='file-item'><button class='file-name-btn'>x.pdf</button><a class='download-icon'>t</a></div>"
        let web = WebPage(url: SourceKind.docIn.url, autoStart: false)
        web.loadForTest("""
        <div class="file-list">\(item)\(item)</div><iframe></iframe>
        <script>
        const items = [...document.querySelectorAll('.file-item')];
        // Tệp mở sẵn tải rất chậm: chọn tệp khác lúc này không được nhận nhầm nó.
        const open = (i, delay = 1200) => {
          items.forEach((x, k) => x.classList.toggle('is-active', k === i));
          setTimeout(() => {
            document.querySelector('iframe').contentWindow.PDFViewerApplication =
              { pdfDocument: { getData: async () => new TextEncoder().encode('%PDF-' + i) } };
          }, delay);
        };
        items.forEach((x, i) => {
          x.querySelector('button').onclick = () => open(i);
          x.querySelector('a').href = URL.createObjectURL(new Blob(['<html>loi</html>']));
        });
        open(1, 7000);
        </script>
        """)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        for index in [0, 1, 1] {
            let url = try await web.downloadFile(index, type: "pdf")
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "%PDF-\(index)")
        }
        WebPage.deleteFiles()
    }

    func testErrorPageIsNotTreatedAsFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("<html>lỗi</html>".utf8).write(to: url)
        XCTAssertThrowsError(try WebPage.checked(url, type: "docx"))
        try Data("%PDF-1.7".utf8).write(to: url)
        XCTAssertEqual(try WebPage.checked(url, type: "").pathExtension, "pdf")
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
