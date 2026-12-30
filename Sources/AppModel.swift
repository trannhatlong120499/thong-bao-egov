import SwiftUI
import WebKit

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    /// Lịch họp đọc trước để lời nhắc luôn mới nhất.
    static let fullOrder: [SourceKind] = [.meeting, .docIn, .docOut]

    @Published private(set) var data = SavedData()
    @Published private(set) var progress: String?
    /// Danh sách đang đọc ở lượt kiểm tra.
    @Published private(set) var checking: SourceKind?
    /// Danh sách đầy đủ của từng tab đang tải gì, và tab nào đang mở một văn bản.
    @Published var loading: [SourceKind: LoadState] = [:]
    @Published var reading: [SourceKind: Bool] = [:]
    @Published private(set) var errors: [SourceKind: String] = [:]
    @Published private(set) var storageError: String?
    /// Lần kiểm tra xong gần nhất từ khi mở app; danh sách đầy đủ đợi mốc này mới tải,
    /// để hai WebView không cùng gia hạn phiên đăng nhập một lúc.
    @Published private(set) var lastCheck: Date?
    @Published var tab: SourceKind = .docIn
    @Published var showLogin = false
    @Published var askLogin = false

    let reader = Reader()
    private let storage = Storage()
    private var loaded = false
    private var running: (task: Task<Void, Never>, full: Bool)?
    private var hold = UIBackgroundTaskIdentifier.invalid
    let demo: Bool
    /// Tăng để các tab bỏ danh sách đang giữ, hoặc tải lại toàn bộ.
    @Published private(set) var clearCount = 0
    @Published private(set) var reloadCount = 0

    private init() {
        let info = ProcessInfo.processInfo
        // Kiểm thử và ảnh chụp giao diện không được chạm vào eGov thật.
        demo = info.arguments.contains("-demo") || info.environment["XCTestConfigurationFilePath"] != nil
        WebPage.deleteFiles()
        if demo { loaded = true } else { load() }
        #if DEBUG
        if info.arguments.contains("-demo") { loadDemo() }
        #endif
    }

    // MARK: Lưu trữ

    @discardableResult
    private func load() -> Bool {
        if loaded { return true }
        guard let saved = try? storage.load() else { return false }
        data = saved
        loaded = true
        return true
    }

    private func save() {
        guard loaded, !demo else { return }
        do {
            try storage.save(data)
            storageError = nil
        } catch {
            storageError = "Không lưu được dữ liệu: \(error.localizedDescription)"
        }
    }

    // MARK: Kiểm tra khi app đang mở

    func appOpened() async {
        load()
        Storage.excludeWebKitFromBackup()
        guard !demo else { return }
        KeepAlive.shared.start()
        BackgroundRefresh.schedule()
        await Notifier.requestPermission()
        // Lần trước bị lỗi hoặc hết phiên thì vẫn kiểm tra lại ngay.
        guard Self.isDue(last: lastCheck, now: Date()) || data.needsLogin || !errors.isEmpty else { return }
        await checkAll()
    }

    /// Quay lại app trong vòng 10 phút thì dùng tiếp, không cập nhật. Vừa khởi động (`last` là nil) thì luôn cập nhật.
    nonisolated static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        let passed = now.timeIntervalSince(last)
        // Âm là đồng hồ máy vừa bị chỉnh lùi.
        return passed >= 10 * 60 || passed < 0
    }

    func checkAll() async {
        guard !demo else { return }
        while let current = running {
            // Lượt nền còn dở thì dừng, để người dùng khỏi phải đợi nó.
            if !current.full { current.task.cancel() }
            await current.task.value
            // Lượt cũ bị iOS cắt ngang khi rời app thì phải đọc lại.
            if current.full && !current.task.isCancelled { return }
        }
        // Đang đăng nhập thì không chen ngang.
        guard !showLogin, load() else { return }
        let task = Task {
            await runFull()
            running = nil
        }
        running = (task, true)
        await task.value
    }

    private func runFull() async {
        // Xin iOS thêm ít giây nếu người dùng rời app giữa lúc đang đọc.
        hold = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.running?.task.cancel()
            self?.releaseHold()
        }
        defer { releaseHold(); progress = nil; checking = nil }

        for kind in Self.fullOrder {
            progress = "Đang đọc \(kind.label)…"
            checking = kind
            do {
                await store(kind, try await reader.read(kind))
            } catch is CancellationError {
                return
            } catch ReadError.needLogin {
                await sessionExpired()
                return
            } catch {
                errors[kind] = error.localizedDescription
            }
        }
        lastCheck = Date()
    }

    /// Việc cần phủ khung tải ở tab đang mở; nil thì cho thao tác bình thường.
    var overlay: LoadState? {
        guard !showLogin, !askLogin, reading[tab] != true else { return nil }
        if progress != nil { return LoadState(title: "Đang cập nhật từ eGov") }
        return loading[tab]
    }

    private func releaseHold() {
        guard hold != .invalid else { return }
        UIApplication.shared.endBackgroundTask(hold)
        hold = .invalid
    }

    // MARK: Kiểm tra ở nền

    func beginBackgroundRun() -> UUID? {
        guard load() else { return nil }
        let run = BackgroundRun()
        data.runs.insert(run, at: 0)
        data.runs = Array(data.runs.prefix(100))
        save()
        return run.id
    }

    func endBackgroundRun(_ id: UUID?, _ result: String) {
        guard let i = data.runs.firstIndex(where: { $0.id == id && $0.end == nil }) else { return }
        data.runs[i].end = Date()
        data.runs[i].result = result
        save()
    }

    /// Văn bản đến và đi trước (thay nhau đứng đầu), rồi lịch họp. Lịch họp lâu chưa đọc thì lên thứ hai
    /// để không bị bỏ mãi khi lượt nền ngắn.
    nonisolated static func backgroundOrder(turn: Int, meetingAt: Date?, now: Date) -> [SourceKind] {
        let docs: [SourceKind] = turn % 2 == 0 ? [.docIn, .docOut] : [.docOut, .docIn]
        let stale = meetingAt.map { now.timeIntervalSince($0) > 12 * 3600 } ?? true
        return stale ? [docs[0], .meeting, docs[1]] : docs + [.meeting]
    }

    /// Đọc lần lượt các danh sách cho tới khi hết `seconds`.
    func checkInBackground(_ id: UUID?, seconds: TimeInterval) async -> (ok: Bool, result: String) {
        guard !demo else { return (true, "Dữ liệu mẫu") }
        guard loaded else { return (false, "Máy chưa mở khoá lần đầu, chưa đọc được dữ liệu") }
        guard !showLogin else { return (false, "Bỏ qua: đang mở màn hình đăng nhập") }
        guard running == nil else { return (true, "Bỏ qua: app đang tự kiểm tra") }

        let deadline = Date().addingTimeInterval(seconds)
        let order = Self.backgroundOrder(turn: data.nextBackground, meetingAt: data.lists[SourceKind.meeting.rawValue]?.updatedAt, now: Date())
        data.nextBackground = (data.nextBackground + 1) % 2
        save()

        var parts: [String] = []
        var ok = false, done = 0
        // Ghi dần vào nhật ký, để iOS cắt ngang thì vẫn biết đã đọc tới đâu.
        func note(_ text: String) {
            parts.append(text)
            if let i = data.runs.firstIndex(where: { $0.id == id && $0.end == nil }) { data.runs[i].result = parts.joined(separator: " · ") }
        }
        let task = Task {
            reading: for kind in order {
                let left = deadline.timeIntervalSinceNow
                guard left > 6 else { note("\(kind.label): để lượt sau"); continue }
                do {
                    let items = try await reader.read(kind, limit: min(45, left))
                    let fresh = await store(kind, items)
                    note("\(kind.label): \(fresh) mới")
                    ok = true
                    done += 1
                } catch is CancellationError {
                    note("\(kind.label): bị dừng")
                    break reading
                } catch ReadError.needLogin {
                    await sessionExpired()
                    note("Hết phiên, cần đăng nhập lại")
                    ok = false
                    break reading
                } catch {
                    note("\(kind.label): \(error.localizedDescription)")
                }
            }
            // Đọc đủ cả ba danh sách thì mở app trong 10 phút tới khỏi cập nhật lại.
            if done == order.count { lastCheck = Date() }
            running = nil
        }
        running = (task, false)
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        return (ok, parts.joined(separator: " · "))
    }

    /// Kết quả ghi được tới lúc này của một lượt nền còn dở.
    func partialResult(_ id: UUID?) -> String? {
        let result = data.runs.first { $0.id == id }?.result
        return result == BackgroundRun().result ? nil : result
    }

    func setScheduleError(_ message: String?) {
        guard data.scheduleError != message else { return }
        data.scheduleError = message
        save()
    }

    // MARK: Kết quả

    @discardableResult
    private func store(_ kind: SourceKind, _ items: [Item]) async -> Int {
        var (snapshot, fresh) = Snapshot.merge(old: data.lists[kind.rawValue], items: items, kind: kind, now: Date())
        snapshot.total = reader.total
        data.lists[kind.rawValue] = snapshot
        data.needsLogin = false
        errors[kind] = nil
        save()
        Notifier.clearLogin()
        await Notifier.announce(kind, fresh)
        if kind == .meeting { await Notifier.syncReminders(items) }
        return fresh.count
    }

    /// Chỉ báo một lần cho tới khi đọc lại được.
    private func sessionExpired() async {
        guard !data.needsLogin else { return }
        data.needsLogin = true
        save()
        if UIApplication.shared.applicationState == .active {
            askLogin = true
        } else {
            await Notifier.sessionExpired()
        }
    }

    // MARK: Đăng nhập và xoá dữ liệu

    func openLogin() {
        running?.task.cancel()
        showLogin = true
    }

    func reloadEverything() { reloadCount += 1 }

    func clear(includingSession: Bool) async {
        while let current = running {
            current.task.cancel()
            await current.task.value
        }
        reader.unload()
        WebPage.deleteFiles()
        Notifier.clearAll()
        storage.delete()
        await ListStore.shared.deleteAll()
        clearCount += 1
        data = SavedData()
        loaded = true
        errors = [:]
        lastCheck = nil
        if includingSession {
            await WKWebsiteDataStore.default().removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            data.needsLogin = true
            save()
        }
    }

    #if DEBUG
    /// Dữ liệu bịa để chụp ảnh giao diện.
    private func loadDemo() {
        func doc(_ n: Int, _ title: String, unread: Bool = false, urgency: String = "Thường", secret: Bool = false) -> Item {
            var x = Item()
            x.no = String(format: "%02d/VD-TEST", n); x.title = secret ? "(Văn bản có độ mật, mở eGov để xem)" : title; x.secret = secret
            x.issued = String(format: "%02d/01/2030", 20 - n); x.serial = "\(40 - n)"; x.unread = unread; x.viewed = !unread
            x.urgency = urgency; x.from = "Cơ quan Ví dụ"; x.kind = "Công văn"; x.signer = "Người Ký Mẫu"
            return x
        }
        func meet(_ hours: Double, _ title: String) -> Item {
            let start = Date().addingTimeInterval(hours * 3600)
            var x = Item()
            x.date = start.formatted(with: "yyyy-MM-dd"); x.start = start.formatted(with: "HH:mm")
            x.end = start.addingTimeInterval(3600).formatted(with: "HH:mm")
            x.title = title; x.place = "Phòng họp mẫu"; x.host = "Người Chủ Trì Mẫu"
            return x
        }
        let docs = [doc(1, "V/v dữ liệu mẫu để kiểm tra giao diện, trích yếu dài hơn một dòng để xem cách xuống dòng", unread: true),
                    doc(2, "Kế hoạch mẫu số hai", urgency: "Khẩn"),
                    doc(3, "", unread: true, secret: true),
                    doc(4, "Báo cáo mẫu về một nội dung bịa, dùng để thử danh sách có nhiều văn bản"),
                    doc(5, "Thông báo mẫu số năm", unread: true, urgency: "Hỏa tốc"),
                    doc(6, "Quyết định mẫu về việc ban hành một quy định không có thật, trích yếu rất dài để chắc chắn phải cắt bớt sau ba dòng khi hiện trên màn hình điện thoại, phần còn lại xem ở tab Thông tin"),
                    doc(7, "Giấy mời mẫu số bảy")]
        let meetings = [meet(-3, "Họp mẫu đã qua"), meet(1.4, "Họp thử nghiệm giao diện"), meet(26, "Họp mẫu ngày mai")]
        for (kind, items) in [(SourceKind.docIn, docs), (.docOut, docs), (.meeting, meetings)] {
            var s = Snapshot(items: items)
            s.seen[items[0].key(kind)] = Date().timeIntervalSince1970
            data.lists[kind.rawValue] = s
        }
        data.runs = [BackgroundRun(end: Date(), kind: .docIn, result: "Xong: 2 mục, 1 mới")]
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-checking") { progress = "Đang đọc…"; checking = .docIn }
        if let i = args.firstIndex(of: "-tab"), i + 1 < args.count { tab = SourceKind(rawValue: args[i + 1]) ?? .docIn }
    }
    #endif
}
