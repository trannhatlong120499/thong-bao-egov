import XCTest
@testable import EGovNotify

/// Mọi dữ liệu trong tệp này đều bịa.
final class LogicTests: XCTestCase {
    private func doc(_ no: String, secret: Bool = false) -> Item {
        var x = Item(); x.no = no; x.title = "Trích yếu \(no)"; x.issued = "01/01/2030"; x.secret = secret
        return x
    }

    private func meeting(_ date: String, _ start: String, _ title: String = "Họp mẫu") -> Item {
        var x = Item(); x.date = date; x.start = start; x.title = title
        return x
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testFirstReadIsSilentThenOnlyNewItems() {
        let now = date("2030-01-01T00:00:00Z")
        let (first, none) = Snapshot.merge(old: nil, items: [doc("1"), doc("2")], kind: .docIn, now: now)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(first.isNew(doc("1"), .docIn, now: now))
        let (second, fresh) = Snapshot.merge(old: first, items: [doc("3"), doc("1")], kind: .docIn, now: now)
        XCTAssertEqual(fresh, [doc("3")])
        XCTAssertTrue(second.isNew(doc("3"), .docIn, now: now))
        XCTAssertTrue(Snapshot.merge(old: second, items: [doc("2"), doc("3")], kind: .docIn, now: now).fresh.isEmpty)
    }

    func testOlderDocumentsSlidingUpAreNotNew() {
        func d(_ no: String, _ day: String) -> Item { var x = doc(no); x.received = day; return x }
        let (first, _) = Snapshot.merge(old: nil, items: [d("3", "03/02/2030"), d("2", "02/02/2030")], kind: .docIn, now: Date())
        let fresh = Snapshot.merge(old: first, items: [d("4", "04/02/2030 08:00"), d("2", "02/02/2030"), d("1", "31/01/2030"),
                                                       d("5", "05/02/2030")], kind: .docIn, now: Date()).fresh
        XCTAssertEqual(fresh.map(\.no), ["4", "5"])
    }

    func testAlreadyViewedIncomingIsNotNew() {
        var read = doc("2"); read.viewed = true
        let (first, _) = Snapshot.merge(old: nil, items: [doc("1")], kind: .docIn, now: Date())
        XCTAssertEqual(Snapshot.merge(old: first, items: [doc("3"), read, doc("1")], kind: .docIn, now: Date()).fresh.map(\.no), ["3"])
    }

    func testBiggerPageIsSilentOnce() {
        let (first, _) = Snapshot.merge(old: nil, items: (1...10).map { doc("\($0)") }, kind: .docOut, now: Date())
        let (next, none) = Snapshot.merge(old: first, items: (1...200).map { doc("\($0)") }, kind: .docOut, now: Date())
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(Snapshot.merge(old: next, items: (1...201).map { doc("\($0)") }, kind: .docOut, now: Date()).fresh.count, 1)
    }

    func testMeetingTimeLeftAndUrgency() {
        var x = meeting("2030-01-03", "08:00")
        x.end = "09:30"
        func left(_ s: String) -> String? { x.timeLeft(now: date(s)) }
        XCTAssertEqual(left("2030-01-03T00:15:00Z"), "Còn 45 phút")
        XCTAssertEqual(left("2030-01-02T22:30:00Z"), "Còn 2 giờ 30 phút")
        XCTAssertEqual(left("2030-01-01T00:00:00Z"), "Còn 2 ngày")
        XCTAssertEqual(left("2030-01-03T02:00:00Z"), "Đang diễn ra")
        XCTAssertNil(left("2030-01-03T02:30:00Z"))
        var d = doc("1")
        XCTAssertFalse(d.isUrgent)
        d.urgency = "Thường"; XCTAssertFalse(d.isUrgent)
        d.urgency = "Hỏa tốc"; XCTAssertTrue(d.isUrgent)
    }

    func testNewestFirstAndFieldSearch() {
        func d(_ no: String, _ day: String) -> Item { var x = doc(no); x.issued = day; x.serial = "S" + no; return x }
        let items = [d("a", "02/01/2030"), d("b", ""), d("c", "31/12/2029"), d("d", "02/01/2030 09:30"), d("e", "02/01/2030")]
        XCTAssertEqual(items.newestFirst.map(\.no), ["d", "a", "e", "c", "b"])
        XCTAssertFalse(items.isNewestFirst)
        XCTAssertTrue(items[0].matches("sa", field: .serial))
        XCTAssertFalse(items[0].matches("sa", field: .title))
        XCTAssertTrue(items[0].matches("trich yeu", field: .title))
    }

    func testSwitchingFromUnreadToAllIsSilentOnce() {
        var old = Snapshot(items: [doc("1")]); old.seen = [doc("1").key(.docIn): 0]
        let (next, none) = Snapshot.merge(old: old, items: [doc("2"), doc("1")], kind: .docIn, now: Date())
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(Snapshot.merge(old: next, items: [doc("3"), doc("2")], kind: .docIn, now: Date()).fresh.map(\.no), ["3"])
        XCTAssertEqual(Snapshot.merge(old: old, items: [doc("2")], kind: .docOut, now: Date()).fresh.count, 1)
    }

    func testEmptyFirstReadStillCountsAsBaseline() {
        let (first, _) = Snapshot.merge(old: nil, items: [], kind: .docIn, now: Date())
        XCTAssertEqual(Snapshot.merge(old: first, items: [doc("1")], kind: .docIn, now: Date()).fresh.count, 1)
    }

    func testNotificationTexts() {
        XCTAssertEqual(Notifier.texts(.docIn, (1...4).map { doc("\($0)") }).count, 4)
        XCTAssertEqual(Notifier.texts(.docIn, (1...5).map { doc("\($0)") }).count, 1)
        let normal = Notifier.texts(.docIn, [doc("9")])[0]
        XCTAssertTrue(normal.title.contains("9") && normal.body.contains("Trích yếu 9"))
        XCTAssertFalse(Notifier.texts(.docIn, [doc("9", secret: true)])[0].body.contains("Trích yếu"))
    }

    func testStartDateUsesVietnamTime() {
        XCTAssertEqual(meeting("2030-01-02", "08:00").startDate, date("2030-01-02T01:00:00Z"))
        XCTAssertNil(meeting("2030-01-02", "00000").startDate)
        XCTAssertNil(meeting("", "08:00").startDate)
    }

    func testReminderPlan() {
        let now = date("2030-01-02T00:45:00Z") // 07:45 giờ Việt Nam
        let plan = Reminder.plan([meeting("2030-01-02", "09:00"), meeting("2030-01-02", "08:00"),
                                  meeting("2030-01-02", "08:30"), meeting("2030-01-02", "08:30")], now: now)
        XCTAssertEqual(plan.map(\.item.start), ["08:30", "09:00"])
        let parts = plan[0].trigger.dateComponents
        XCTAssertEqual([parts.hour, parts.minute], [8, 0])
        XCTAssertEqual(parts.timeZone?.identifier, "Asia/Ho_Chi_Minh")
        XCTAssertEqual(plan[0].trigger.nextTriggerDate(), date("2030-01-02T01:00:00Z"))

        let many = (0..<60).map { meeting("2030-02-01", "10:00", "Họp \($0)") }
        XCTAssertEqual(Reminder.plan(many, now: now).count, 50)
        XCTAssertNotEqual(Reminder.plan([meeting("2030-02-01", "10:00")], now: now)[0].id,
                          Reminder.plan([meeting("2030-02-01", "11:00")], now: now)[0].id)
    }

    @MainActor func testWebErrorShowsHostButNeverQuery() {
        let tls = NSError(domain: "kCFErrorDomainCFNetwork", code: -1200, userInfo: ["_kCFStreamErrorCodeKey": -9816])
        let error = NSError(domain: NSURLErrorDomain, code: -1200, userInfo: [
            NSURLErrorFailingURLErrorKey: URL(string: "https://sso.example.invalid/a?code=BIMAT")!, NSUnderlyingErrorKey: tls])
        XCTAssertTrue(error.webSummary.contains("sso.example.invalid"))
        XCTAssertTrue(error.webSummary.contains("-1200 > -1200/-9816"))
        XCTAssertFalse(error.webSummary.contains("BIMAT"))
    }

    func testDocumentLinkStaysOnEGov() {
        var x = doc("1")
        XCTAssertNil(x.documentURL)
        x.link = "//example.invalid/document/1"; XCTAssertNil(x.documentURL)
        x.link = "/document/xem-den-xem?documentId=1&t=0"
        XCTAssertEqual(x.documentURL?.host, EGov.host)
        XCTAssertEqual(x.key(.docIn), doc("1").key(.docIn), "liên kết không được làm văn bản cũ thành mới")
    }

    func testServerTrustHelper() {
        XCTAssertNotNil(ServerTrust.crossCertificate)
        XCTAssertFalse(ServerTrust.allows(URL(string: "http://id.vnpthub.vn/")))
        XCTAssertTrue(ServerTrust.allows(URL(string: "https://id.vnpthub.vn/")))
    }

    func testSearchIgnoresAccents() {
        var x = doc("12/VD"); x.title = "Đề nghị báo cáo"
        XCTAssertTrue(x.matches("de nghi"))
        XCTAssertTrue(x.matches("ĐỀ 12/vd"))
        XCTAssertFalse(x.matches("quyet dinh"))
        XCTAssertTrue(x.matches(" "))
    }

    func testStorageRoundTripProtectionAndBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = Storage(file: folder.appendingPathComponent("data.json"))
        XCTAssertTrue(try storage.load().lists.isEmpty)
        var data = SavedData()
        data.lists["docIn"] = Snapshot(items: [doc("1")])
        try storage.save(data)
        XCTAssertEqual(try storage.load().lists["docIn"]?.items, [doc("1")])
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
}
