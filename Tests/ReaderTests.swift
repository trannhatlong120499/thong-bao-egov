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

    /// Mô phỏng Văn bản đi: 265 văn bản, 208 chưa xem đứng trước, 57 đã xem dồn cuối; 10 dòng mỗi trang.
    /// Số trang đổi trước khi dữ liệu về, đợi 1,5 giây rồi mới tìm hoặc đổi số dòng.
    private let bigTable = """
    <div class="data-table-container"><ng-select><div class="ng-select-container"><div class="ng-value">10</div><input id="pick"></div></ng-select><input name="term">
    <table><thead><tr><th>Số ký hiệu</th><th>Trích yếu</th><th>Số đi</th><th>Ngày Ban Hành</th></tr>
    <tr><th><input id="fno"></th><th><input id="ftitle"></th><th><input></th><th><input></th></tr></thead><tbody id="rows"></tbody></table>
    <div id="sum"></div><ul class="pagination"><li id="cur" class="active"></li><li id="next"><a title="Trang sau">›</a></li></ul></div><div id="panel"></div>
    <script>
    const $ = (s) => document.querySelector(s), day = (back) => { const d = new Date(2026, 11, 26 - back); return `${d.getDate()}/${d.getMonth() + 1}/${d.getFullYear()}`; };
    const all = [...Array(265)].map((_, i) => i < 208 ? { no: 'CX' + i, unread: true, day: day(i + 1) } : { no: 'DX' + (i - 208), day: day(i - 208) });
    all.forEach((x, i) => { x.n = 1000 - i; x.title = 'Mẫu ' + (i % 100); });
    let page = 1, size = 10, timer;
    function draw() {
      $('#cur').textContent = page;
      setTimeout(() => {
        const list = all.filter((x) => (x.no + x.title).includes($('input[name=term]').value) && x.title.includes($('#ftitle').value));
        $('#rows').innerHTML = list.slice(page * size - size, page * size).map((x) => `<tr><td>${x.no}</td><td><a class="${x.unread ? 'text-unread' : ''}" href="/document/xem-di-xem?documentId=${x.no}">${x.title}</a></td><td>${x.n}</td><td>${x.day}</td></tr>`).join('');
        $('#sum').textContent = ` Tổng số: ${list.length} bản ghi `;
        $('#next').classList.toggle('disabled', page * size >= list.length);
      }, 400);
    }
    const later = () => { clearTimeout(timer); page = 1; timer = setTimeout(draw, 1500); };
    $('#next a').onclick = () => { page++; draw(); };
    document.querySelectorAll('input').forEach((i) => i.onkeyup = later);
    $('.ng-select-container').onmousedown = () => $('#pick').focus() || setTimeout(() => {
      $('#panel').innerHTML = '<div class="ng-dropdown-panel">' + [10, 50, 100, 200].map((n) => `<div class="ng-option">${n}</div>`).join('') + '</div>';
      document.querySelectorAll('.ng-option').forEach((o) => o.onclick = () => { size = +o.textContent; $('.ng-value').textContent = size; $('#panel').innerHTML = ''; later(); });
    }, 100);
    draw();
    </script>
    """

    func testWholeListIsLoadedThenSortedByDate() async throws {
        let list = FullList(kind: .docOut)
        await list.reload { [bigTable] in $0.loadHTMLString(bigTable, baseURL: SourceKind.docOut.url) }
        let focused = try await list.reader.webView.evaluateJavaScript("document.activeElement.tagName") as? String
        XCTAssertEqual(focused, "BODY", "trang ẩn giữ con trỏ thì bàn phím tự bật")
        XCTAssertNil(list.error)
        XCTAssertTrue(list.complete && list.synced && !list.busy)
        XCTAssertEqual([list.items.count, list.total], [265, 265])
        XCTAssertEqual(list.items.first?.no, "DX0", "văn bản đã xem ngày 26/12 phải đứng đầu")
        XCTAssertEqual(list.items.prefix(4).map(\.no), ["DX0", "CX0", "DX1", "CX1"])
        XCTAssertTrue(list.items.isNewestFirst)
        XCTAssertEqual(list.items.filter(\.unread).count, 208)

        await list.search("Mẫu 7", .title)
        XCTAssertEqual(list.items.count, 23)
        XCTAssertTrue(list.items.allSatisfy { $0.title.contains("Mẫu 7") } && list.items.isNewestFirst)
        await list.search("", .all)
        XCTAssertEqual(list.items.count, 265)
        // Cột "Số ký hiệu" cố tình không lọc được để thử ô tìm nhanh.
        await list.search("DX56", .number)
        XCTAssertEqual(list.items.map(\.no), ["DX56"])

        // Trang đầu của lượt kiểm tra khớp tổng số thì không cần mở eGov nữa.
        await list.search("", .all)
        var new = Item()
        new.no = "MOI"; new.title = "Mẫu mới"; new.issued = "27/12/2026"; new.unread = true
        var snapshot = Snapshot(items: [new] + list.items.prefix(9))
        snapshot.total = 270
        let missing = await list.catchUp(snapshot)
        XCTAssertFalse(missing, "còn thiếu văn bản thì phải tải tiếp")
        XCTAssertEqual(list.items.count, 265)
        snapshot.total = 266
        let done = await list.catchUp(snapshot)
        XCTAssertTrue(done && list.items.count == 266 && list.items.first?.no == "MOI")
        XCTAssertNil(list.loadState)
    }

    func testCheckReadsTotal() async throws {
        let reader = Reader()
        let items = try await reader.read(.docOut) { [bigTable] in $0.loadHTMLString(bigTable, baseURL: SourceKind.docOut.url) }
        XCTAssertEqual([items.count, reader.total], [10, 265])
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
        // Máy chạy kiểm thử có lúc chậm: chờ trang giả hiện ra đã.
        for _ in 0..<40 {
            if await web.evaluate("String(document.querySelectorAll('.file-item.is-active').length)") == "1" { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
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
