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
        URL(string: EGov.base + path + query)!
    }

    /// Mục "Tất cả" trên eGov: gồm cả văn bản đã xem và chưa xem.
    private var query: String {
        switch self {
        case .docIn: return "?type=all"
        case .docOut: return "?type=vanbandi"
        case .meeting: return ""
        }
    }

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
struct Item: Codable, Hashable {
    var no = "", title = "", issued = "", received = "", urgency = "", from = "", kind = "", signer = ""
    var date = "", start = "", end = "", host = "", place = "", people = "", link = "", serial = ""
    var secret = false, unread = false, viewed = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: k) ?? "" }
        no = try s(.no); title = try s(.title); issued = try s(.issued); received = try s(.received)
        urgency = try s(.urgency); from = try s(.from); kind = try s(.kind); signer = try s(.signer)
        date = try s(.date); start = try s(.start); end = try s(.end); host = try s(.host)
        place = try s(.place); people = try s(.people); link = try s(.link); serial = try s(.serial)
        secret = try c.decodeIfPresent(Bool.self, forKey: .secret) ?? false
        unread = try c.decodeIfPresent(Bool.self, forKey: .unread) ?? false
        viewed = try c.decodeIfPresent(Bool.self, forKey: .viewed) ?? false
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
    var dayNumber: Int? { sortKey.map { $0 / 10000 } }

    /// Như trên, kèm giờ phút nếu trang có ghi: yyyymmddHHMM.
    var sortKey: Int? {
        for text in [received, issued] { if let key = Item.dateKey(text) { return key } }
        return nil
    }

    /// Đọc "20/01/2030 08:05" bằng một lượt quét, vì phải làm cho hàng nghìn văn bản.
    private static func dateKey(_ text: String) -> Int? {
        var a = 0, b = 0, number = 0, digits = 0
        // Dấu đứng ngay trước số đang đọc và trước số liền trước nó.
        var mark: UInt8 = 0, markBefore: UInt8 = 0
        var day: Int?, time = 0, hasTime = false
        func isDigit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
        for c in Array(text.utf8) + [32] {
            if isDigit(c) { number = min(number * 10 + Int(c) - 48, 99_999_999); digits += 1; continue }
            if digits > 0 {
                if mark == 47, markBefore == 47, digits == 4, day == nil { day = number * 10000 + b * 100 + a }
                if mark == 58, !hasTime { time = b * 100 + number; hasTime = true }
                a = b; b = number; markBefore = mark; mark = c
            } else { mark = 0; markBefore = 0 }
            number = 0; digits = 0
        }
        return day.map { $0 * 10000 + time }
    }

    /// Giờ bắt đầu theo giờ Việt Nam; nil nếu trang không ghi rõ ngày giờ.
    var startDate: Date? {
        let d = date.split(separator: "-").compactMap { Int($0) }
        let t = start.split(separator: ":").compactMap { Int($0) }
        guard d.count == 3, t.count == 2 else { return nil }
        return EGov.calendar.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1]))
    }

    /// Khẩn, thượng khẩn, hoả tốc…
    var isUrgent: Bool { !["", "thường", "bình thường"].contains(urgency.lowercased()) }

    /// "Đang diễn ra", "Còn 45 phút"…; nil nếu đã qua hoặc không rõ giờ.
    func timeLeft(now: Date) -> String? {
        guard let startDate else { return nil }
        let minutes = Int((startDate.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 {
            var last = self
            last.start = end
            return (last.startDate ?? startDate.addingTimeInterval(3600)) > now ? "Đang diễn ra" : nil
        }
        if minutes < 60 { return "Còn \(minutes) phút" }
        if minutes < 24 * 60 { return "Còn \(minutes / 60) giờ" + (minutes % 60 > 0 ? " \(minutes % 60) phút" : "") }
        return "Còn \(minutes / (24 * 60)) ngày"
    }

    func matches(_ query: String, field: SearchField = .all) -> Bool {
        let words = query.searchFolded.split(separator: " ")
        guard !words.isEmpty else { return true }
        switch field {
        case .all: break
        case .title: return words.allSatisfy { title.searchFolded.contains($0) }
        case .serial: return words.allSatisfy { serial.searchFolded.contains($0) }
        case .number: return words.allSatisfy { no.searchFolded.contains($0) }
        }
        let all = [no, serial, title, issued, received, urgency, from, kind, signer, date.dayMonthYear, start, host, place, people]
            .joined(separator: " ").searchFolded
        return words.allSatisfy { all.contains($0) }
    }
}

extension String {
    private static let vietnamese = Locale(identifier: "vi_VN")

    /// Bỏ dấu và chữ hoa để gõ "van ban" vẫn tìm ra "Văn bản".
    var searchFolded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: String.vietnamese)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
    }

    /// "2026-01-31" -> "31/01/2026"
    var dayMonthYear: String { split(separator: "-").reversed().joined(separator: "/") }
}

enum SearchField: String, CaseIterable, Identifiable {
    case all, title, serial, number

    var id: String { rawValue }

    func label(_ kind: SourceKind) -> String {
        switch self {
        case .all: return "Tất cả"
        case .title: return "Trích yếu"
        case .serial: return kind == .docIn ? "Số đến" : "Số đi"
        case .number: return "Số ký hiệu"
        }
    }

    /// Tên cột trên eGov; để trống thì dùng ô tìm nhanh.
    func column(_ kind: SourceKind) -> String { self == .all ? "" : label(kind).lowercased() }
}

extension Array where Element == Item {
    /// Ngày gần nhất trước; cùng ngày thì số đi/số đến lớn trước, rồi tới thứ tự của eGov; không có ngày thì xuống cuối.
    var newestFirst: [Item] {
        map { ($0, $0.sortKey ?? 0, Int($0.serial) ?? 0) }.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.1 != y.1 { return x.1 > y.1 }
            return x.2 == y.2 ? a.offset < b.offset : x.2 > y.2
        }.map(\.element.0)
    }

    var isNewestFirst: Bool {
        let days = compactMap(\.dayNumber)
        return zip(days, days.dropFirst()).allSatisfy { $0 >= $1 }
    }
}

protocol PageReply: Decodable {
    var ready: Bool { get }
}

struct ReadResult: PageReply {
    var ready: Bool
    var items: [Item]?
    var total: Int?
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
    /// Địa chỉ đã đọc. Đổi sang mục khác thì lần đầu chỉ ghi nhớ, không báo.
    var source: String?
    /// Tổng số văn bản eGov ghi lúc đọc, để biết danh sách đầy đủ có thiếu gì không.
    var total: Int?

    func isNew(_ item: Item, _ kind: SourceKind, now: Date = Date()) -> Bool {
        let at = seen[item.key(kind)] ?? 0
        return at > 0 && now.timeIntervalSince1970 - at < 24 * 3600
    }

    /// Gộp lần đọc mới vào bản cũ. Lần đầu (old == nil) chỉ ghi nhớ, không có mục mới.
    static func merge(old: Snapshot?, items: [Item], kind: SourceKind, now: Date) -> (Snapshot, fresh: [Item]) {
        // Bản app trước không ghi địa chỉ; khi đó Văn bản đến chỉ đọc mục "Chưa xem".
        let source = kind.url.absoluteString
        // Số dòng mỗi trang vừa được tăng (10 lên 200) thì cả loạt văn bản cũ hiện ra: cũng chỉ ghi nhớ.
        let silent = old.map {
            ($0.source ?? (kind == .docIn ? "" : source)) != source || (kind != .meeting && items.count > $0.items.count + 20)
        } ?? true
        var seen = old?.seen ?? [:]
        var fresh: [Item] = []
        // Văn bản đã đọc rời danh sách thì văn bản cũ hơn dồn lên: nằm sau mục đã biết cuối cùng
        // và cũ ngày hơn mục đó. Đó không phải văn bản mới.
        let lastKnown = kind == .meeting ? nil : items.lastIndex { seen[$0.key(kind)] != nil }
        for (index, item) in items.enumerated() {
            let key = item.key(kind)
            guard seen[key] == nil else { continue }
            seen[key] = silent ? 0 : now.timeIntervalSince1970
            guard !silent else { continue }
            // Văn bản đã xem trên eGov thì không còn là mới, dù app thấy lần đầu.
            if kind != .meeting, item.viewed {
                seen[key] = 0
                continue
            }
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
        return (Snapshot(items: items, seen: seen, updatedAt: now, source: source), fresh)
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
