import Foundation

enum SourceKind: String, Codable, CaseIterable, Identifiable {
    case docIn, docOut, meeting

    var id: String { rawValue }

    var label: String {
        switch self {
        case .docIn: return "Văn bản đến"
        case .docOut: return "Văn bản đi"
        case .meeting: return "Lịch họp"
        }
    }

    var icon: String {
        switch self {
        case .docIn: return "tray.and.arrow.down"
        case .docOut: return "paperplane"
        case .meeting: return "calendar"
        }
    }

    /// Chỉ phần pathname, không kèm query: reader.js so sánh với location.pathname.
    var path: String {
        switch self {
        case .docIn: return "/document/xem-den-index"
        case .docOut: return "/document/xem-di-index"
        case .meeting: return "/home/default/1"
        }
    }

    var url: URL {
        URL(string: EGov.base + path + (self == .docOut ? "?type=vanbandi" : ""))!
    }

    /// Mục "Tất cả" trên eGov. Trang theo dõi của Văn bản đến chỉ là mục "Chưa xem".
    var allURL: URL { self == .docIn ? URL(string: EGov.base + path + "?type=all")! : url }

    var jsFunction: String { self == .meeting ? "readSchedule" : "readDocs" }
}

enum EGov {
    static let host = "egov1.laocai.gov.vn"
    static let base = "https://" + host
    static let timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }
}

/// Một dòng do reader.js trả về; văn bản và cuộc họp dùng chung, trường nào thiếu thì để trống.
struct Item: Codable, Equatable {
    var no = "", title = "", issued = "", received = "", urgency = "", from = "", kind = "", signer = ""
    var date = "", start = "", end = "", host = "", place = "", people = "", link = ""
    var secret = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: k) ?? "" }
        no = try s(.no); title = try s(.title); issued = try s(.issued); received = try s(.received)
        urgency = try s(.urgency); from = try s(.from); kind = try s(.kind); signer = try s(.signer)
        date = try s(.date); start = try s(.start); end = try s(.end); host = try s(.host)
        place = try s(.place); people = try s(.people); link = try s(.link)
        secret = try c.decodeIfPresent(Bool.self, forKey: .secret) ?? false
    }

    func key(_ source: SourceKind) -> String {
        source == .meeting
            ? [date, start, title, place].joined(separator: "|")
            : [no, issued, secret ? "" : title].joined(separator: "|")
    }

    /// Trang chi tiết trên eGov; nil nếu dữ liệu chưa có liên kết hợp lệ.
    var documentURL: URL? {
        guard link.hasPrefix("/document/"), let url = URL(string: EGov.base + link), url.host == EGov.host else { return nil }
        return url
    }

    /// Ngày nhận (hoặc ban hành) dạng yyyymmdd để so sánh cũ mới.
    var dayNumber: Int? {
        for text in [received, issued] {
            guard let r = text.range(of: #"\d{1,2}/\d{1,2}/\d{4}"#, options: .regularExpression) else { continue }
            let p = text[r].split(separator: "/").compactMap { Int($0) }
            return p[2] * 10000 + p[1] * 100 + p[0]
        }
        return nil
    }

    /// Giờ bắt đầu theo giờ Việt Nam; nil nếu trang không ghi rõ ngày giờ.
    var startDate: Date? {
        let d = date.split(separator: "-").compactMap { Int($0) }
        let t = start.split(separator: ":").compactMap { Int($0) }
        guard d.count == 3, t.count == 2 else { return nil }
        return EGov.calendar.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1]))
    }

    func matches(_ query: String) -> Bool {
        let words = query.searchFolded.split(separator: " ")
        guard !words.isEmpty else { return true }
        let all = [no, title, issued, received, urgency, from, kind, signer, date.dayMonthYear, start, host, place, people]
            .joined(separator: " ").searchFolded
        return words.allSatisfy { all.contains($0) }
    }
}

extension String {
    /// Bỏ dấu và chữ hoa để gõ "van ban" vẫn tìm ra "Văn bản".
    var searchFolded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
    }

    /// "2026-01-31" -> "31/01/2026"
    var dayMonthYear: String { split(separator: "-").reversed().joined(separator: "/") }
}

protocol PageReply: Decodable {
    var ready: Bool { get }
}

struct ReadResult: PageReply {
    var ready: Bool
    var items: [Item]?
}

struct PageResult: PageReply {
    var ready: Bool
    var items: [Item]?
    var page: Int?
    var hasNext: Bool?
    var total: Int?
}

struct Snapshot: Codable {
    var items: [Item] = []
    /// Khoá -> lúc thấy lần đầu (giây từ 1970); 0 là đã có từ lần ghi nhớ đầu tiên.
    var seen: [String: Double] = [:]
    var updatedAt = Date()

    func isNew(_ item: Item, _ kind: SourceKind, now: Date = Date()) -> Bool {
        let at = seen[item.key(kind)] ?? 0
        return at > 0 && now.timeIntervalSince1970 - at < 24 * 3600
    }

    /// Gộp lần đọc mới vào bản cũ. Lần đầu (old == nil) chỉ ghi nhớ, không có mục mới.
    static func merge(old: Snapshot?, items: [Item], kind: SourceKind, now: Date) -> (Snapshot, fresh: [Item]) {
        var seen = old?.seen ?? [:]
        var fresh: [Item] = []
        // Văn bản đã đọc rời danh sách thì văn bản cũ hơn dồn lên: nằm sau mục đã biết cuối cùng
        // và cũ ngày hơn mục đó. Đó không phải văn bản mới.
        let lastKnown = kind == .meeting ? nil : items.lastIndex { seen[$0.key(kind)] != nil }
        for (index, item) in items.enumerated() {
            let key = item.key(kind)
            guard seen[key] == nil else { continue }
            seen[key] = old == nil ? 0 : now.timeIntervalSince1970
            guard old != nil else { continue }
            if let lastKnown, index > lastKnown, let day = item.dayNumber, let known = items[lastKnown].dayNumber, day < known {
                seen[key] = 0
                continue
            }
            if kind == .meeting, let start = item.startDate, start <= now { continue }
            fresh.append(item)
        }
        if seen.count > 3000 {
            let current = Set(items.map { $0.key(kind) })
            let newest = seen.sorted { $0.value > $1.value }.prefix(2000).map(\.key)
            let keep = current.union(newest)
            seen = seen.filter { keep.contains($0.key) }
        }
        return (Snapshot(items: items, seen: seen, updatedAt: now), fresh)
    }
}

struct BackgroundRun: Codable, Identifiable {
    var id = UUID()
    var start = Date()
    var end: Date?
    var kind: SourceKind?
    var result = "Đang chạy (nếu dòng này không đổi: iOS đã dừng app giữa chừng)"
}

struct SavedData: Codable {
    var lists: [String: Snapshot] = [:]
    var needsLogin = false
    var nextBackground = 0
    var runs: [BackgroundRun] = []
    var scheduleError: String?
}
