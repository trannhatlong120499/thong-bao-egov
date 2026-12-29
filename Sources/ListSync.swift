import Foundation

/// Danh sách văn bản đầy đủ đã lưu trên máy.
struct SavedList: Codable {
    var items: [Item]
    /// Số văn bản eGov đếm nhưng không đọc được ở lần tải hết gần nhất (thường là 0).
    var gap: Int
    var fullAt: Date

    /// Lâu lâu tải lại từ đầu để bỏ văn bản đã thu hồi; lần trước còn thiếu thì tải lại sớm hơn.
    func isOld(now: Date = Date()) -> Bool { now.timeIntervalSince(fullAt) > (gap > 0 ? 1 : 7) * 24 * 3600 }
}

/// Đọc, ghi danh sách đầy đủ ngoài luồng giao diện. Cùng thư mục, cùng cách bảo vệ với data.json.
actor ListStore {
    static let shared = ListStore()
    /// Tăng khi xoá dữ liệu, để lượt tải bắt đầu từ trước không ghi lại dữ liệu cũ.
    private(set) var generation = 0

    private func file(_ kind: SourceKind) -> URL { Storage.folder.appendingPathComponent("list-\(kind.rawValue).json") }

    func load(_ kind: SourceKind) -> SavedList? {
        (try? Data(contentsOf: file(kind))).flatMap { try? JSONDecoder().decode(SavedList.self, from: $0) }
    }

    func save(_ list: SavedList, _ kind: SourceKind, generation: Int) {
        guard generation == self.generation else { return }
        try? Storage.write(list, to: file(kind))
    }

    func deleteAll() {
        generation += 1
        for kind in SourceKind.allCases { try? FileManager.default.removeItem(at: file(kind)) }
    }
}

/// Gộp các trang, giữ thứ tự đọc; văn bản trùng thì lấy bản mới hơn.
struct ItemMerger {
    let kind: SourceKind
    private(set) var items: [Item] = []
    private var index: [String: Int] = [:]

    init(_ kind: SourceKind, _ items: [Item] = []) {
        self.kind = kind
        add(items)
    }

    mutating func add(_ more: [Item]) {
        for item in more {
            let id = item.listID(kind)
            if let i = index[id] { items[i] = item } else {
                index[id] = items.count
                items.append(item)
            }
        }
    }

    func contains(_ item: Item) -> Bool { index[item.listID(kind)] != nil }
}

/// Quyết định đọc tới trang nào thì đủ: chưa có gì thì đọc hết, có danh sách cũ thì chỉ đọc phần mới.
struct ListSync {
    private(set) var pages: ItemMerger
    private var all: ItemMerger
    private let hasBase: Bool
    private let gap: Int
    private(set) var pageCount = 0
    private(set) var total = 0

    init(_ kind: SourceKind, base: [Item] = [], gap: Int = 0) {
        pages = ItemMerger(kind)
        all = ItemMerger(kind, base)
        hasBase = !base.isEmpty
        self.gap = gap
    }

    mutating func add(_ items: [Item], total: Int?) {
        pages.add(items)
        if hasBase { all.add(items) }
        pageCount += 1
        self.total = max(total ?? 0, pages.items.count)
    }

    var hasEverything: Bool { hasBase && all.items.count + gap == total }

    /// Danh sách cũ cộng phần vừa đọc đã khớp tổng số của eGov thì không còn văn bản nào sót.
    /// Đọc thêm tới văn bản đã xem (tối đa 3 trang) để cập nhật dấu chưa xem.
    var isUpToDate: Bool {
        hasEverything && (pageCount >= 3 || pages.items.contains { !$0.unread })
    }

    /// Danh sách cũ gộp phần mới, dùng khi `isUpToDate`.
    var updated: [Item] {
        var items = all.items
        // eGov xếp chưa xem trước. Thấy rõ chỗ chuyển sang đã xem thì mọi văn bản chưa xem đều đã đọc tới,
        // nên văn bản cũ còn đánh dấu chưa xem mà không thấy ở đây là đã xem trên máy khác.
        let read = pages.items
        if let first = read.firstIndex(where: { !$0.unread }), first > 0,
           !read[first...].contains(where: \.unread),
           let a = read[first - 1].dayNumber, let b = read[first].dayNumber, b > a {
            for i in items.indices where items[i].unread && !pages.contains(items[i]) {
                items[i].unread = false
                items[i].viewed = true
            }
        }
        return items.newestFirst
    }
}

enum DocFilter { case all, unread, urgent }

/// Kết quả lọc để hiện; tính ngoài luồng giao diện vì có thể tới hàng nghìn văn bản.
struct ShownDocs {
    var items: [Item]
    var all: Int, unread: Int, urgent: Int

    init(_ source: [Item], query: String?, field: SearchField, filter: DocFilter) {
        let found = query.map { q in source.filter { $0.matches(q, field: field) } } ?? source
        let unread = found.filter(\.unread), urgent = found.filter(\.isUrgent)
        all = found.count
        self.unread = unread.count
        self.urgent = urgent.count
        items = filter == .unread ? unread : filter == .urgent ? urgent : found
    }
}

extension Int {
    /// 6800 -> "6.800"
    var grouped: String { formatted(.number.locale(Locale(identifier: "vi_VN"))) }
}

extension TimeInterval {
    var aboutLeft: String {
        self < 55 ? "còn khoảng \(Int((self / 10).rounded(.up)) * 10) giây" : "còn khoảng \(Int((self / 60).rounded(.up))) phút"
    }
}
