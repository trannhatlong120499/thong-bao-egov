import UserNotifications

struct Reminder: Equatable {
    static let lead: TimeInterval = 30 * 60
    static let limit = 50
    static let prefix = "meet:"

    var id: String
    var fire: Date
    var item: Item

    /// Các lần nhắc cần có: họp gần nhất trước, giờ nhắc còn ở tương lai, tối đa 50.
    static func plan(_ items: [Item], now: Date) -> [Reminder] {
        var used = Set<String>()
        let all = items.compactMap { item -> Reminder? in
            guard let start = item.startDate else { return nil }
            let fire = start.addingTimeInterval(-lead)
            let id = prefix + item.key(.meeting)
            guard fire > now, used.insert(id).inserted else { return nil }
            return Reminder(id: id, fire: fire, item: item)
        }
        return Array(all.sorted { $0.fire < $1.fire }.prefix(limit))
    }

    var trigger: UNCalendarNotificationTrigger {
        var parts = EGov.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        parts.calendar = EGov.calendar
        parts.timeZone = EGov.timeZone
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }
}

enum Notifier {
    private static var center: UNUserNotificationCenter { .current() }
    static let loginID = "login"

    static func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func texts(_ kind: SourceKind, _ fresh: [Item]) -> [(title: String, body: String)] {
        if fresh.count > 4 {
            return [("\(fresh.count) mục mới: \(kind.label)", "Mở app để xem danh sách.")]
        }
        return fresh.map { x in
            if kind == .meeting {
                return ("Lịch họp mới: \(x.start) ngày \(x.date.dayMonthYear)", lines(x.title, x.place))
            }
            return ("\(kind.label): \(x.no.isEmpty ? "chưa có số" : x.no)",
                    x.secret ? "Văn bản có độ mật, mở eGov để xem." : x.title)
        }
    }

    static func announce(_ kind: SourceKind, _ fresh: [Item]) async {
        for text in texts(kind, fresh) {
            await add("new:" + UUID().uuidString, text.title, text.body, tab: kind, trigger: nil)
        }
    }

    static func sessionExpired() async {
        await add(loginID, "Cần đăng nhập lại eGov", "Phiên đăng nhập đã hết. Bấm để mở app và đăng nhập.",
                  tab: nil, trigger: nil)
    }

    /// Đặt lại lịch nhắc cho khớp lịch họp vừa đọc; họp đã huỷ hoặc đổi giờ thì xoá lời nhắc cũ.
    static func syncReminders(_ items: [Item], now: Date = Date()) async {
        let plan = Reminder.plan(items, now: now)
        let wanted = Set(plan.map(\.id))
        let old = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(Reminder.prefix) && !wanted.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for r in plan {
            await add(r.id, "Còn 30 phút: họp lúc \(r.item.start)", lines(r.item.title, r.item.place),
                      tab: .meeting, trigger: r.trigger)
        }
    }

    static func clearLogin() {
        center.removeDeliveredNotifications(withIdentifiers: [loginID])
    }

    static func clearAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private static func lines(_ parts: String...) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func add(_ id: String, _ title: String, _ body: String,
                            tab: SourceKind?, trigger: UNNotificationTrigger?) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let tab { content.userInfo = ["tab": tab.rawValue] }
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
