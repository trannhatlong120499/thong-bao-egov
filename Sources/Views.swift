import SwiftUI
import UserNotifications

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = true
    @State private var checkAfterLogin = false
    /// Khung tải đang hiện; giữ thêm một nhịp để không nháy giữa hai bước.
    @State private var overlay: LoadState?
    @State private var overlayHidden = false
    @State private var now = Date()

    /// Cuộc họp đang diễn ra hoặc bắt đầu trong 12 giờ tới.
    private var nextMeeting: Item? {
        (model.data.lists[SourceKind.meeting.rawValue]?.items ?? [])
            .filter { $0.timeLeft(now: now) != nil && $0.startDate! < now.addingTimeInterval(12 * 3600) }
            .min { $0.startDate! < $1.startDate! }
    }

    var body: some View {
        ZStack {
            ReaderHost(reader: model.reader).accessibilityHidden(true)
            TabView(selection: $model.tab) {
                ForEach(SourceKind.allCases) { kind in
                    screen(kind)
                        .tabItem { Label(kind.label, systemImage: kind.icon) }
                        .tag(kind)
                }
            }
            .modernTabs(showAccessory: nextMeeting != nil && model.tab != .meeting && model.reading[model.tab] != true) {
                if let nextMeeting { NextMeetingBar(item: nextMeeting) { model.tab = .meeting } }
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .accessibilityHidden(overlay != nil)
            if let overlay {
                LoadingOverlay(state: overlay, icon: (model.checking ?? model.tab).icon, checking: model.checking) {
                    overlayHidden = true
                    withAnimation { self.overlay = nil }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.04)))
                .zIndex(1)
            }
        }
        .task(id: model.overlay) { await updateOverlay(model.overlay) }
        .task {
            // Mỗi phút xem lại cuộc họp nào sắp tới.
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .onAppear { phaseChanged(phase) }
        .onChange(of: phase) { phaseChanged($0) }
        .alert("Phiên đăng nhập đã hết", isPresented: $model.askLogin) {
            Button("Đăng nhập") { model.openLogin() }
            Button("Để sau", role: .cancel) {}
        } message: {
            Text("Đăng nhập lại eGov để tiếp tục cập nhật. Dữ liệu cũ vẫn được giữ.")
        }
        .fullScreenCover(isPresented: $model.showLogin, onDismiss: {
            guard checkAfterLogin else { return }
            checkAfterLogin = false
            Task { await model.checkAll() }
        }) {
            LoginView { checkAfterLogin = true }
        }
    }

    private func updateOverlay(_ state: LoadState?) async {
        if let state {
            guard !overlayHidden else { return }
            if overlay == nil {
                // Bàn phím nằm trên mọi lớp phủ nên phải cất đi.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                withAnimation(.easeOut(duration: 0.25)) { overlay = state }
            } else { overlay = state }
            return
        }
        try? await Task.sleep(nanoseconds: model.reading[model.tab] == true ? 0 : 500_000_000)
        guard !Task.isCancelled else { return }
        overlayHidden = false
        withAnimation(.easeOut(duration: 0.3)) { overlay = nil }
    }

    @ViewBuilder private func screen(_ kind: SourceKind) -> some View {
        if kind == .meeting { MeetingsScreen() } else { DocumentsScreen(kind: kind) }
    }

    private func phaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // Hộp thoại hệ thống cũng làm app "active" lại; chỉ kiểm tra khi thật sự mở app.
            guard wasInBackground else { return }
            wasInBackground = false
            Task { await model.appOpened() }
        case .background:
            wasInBackground = true
            BackgroundRefresh.schedule()
        default: break
        }
    }
}

/// Thanh kính nhỏ trên thanh tab; chạm để sang Lịch họp.
private struct NextMeetingBar: View {
    let item: Item
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            // Tính lại mỗi phút để "Còn … phút" luôn đúng.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HStack(spacing: 10) {
                    Image(systemName: "calendar").font(.body.weight(.semibold)).foregroundStyle(Color.accentColor)
                    Text("\(Text(item.start).font(.subheadline.bold().monospacedDigit())) \(item.title)")
                        .font(.subheadline).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(item.timeLeft(now: context.date) ?? "").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor).fixedSize()
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Mở Lịch họp")
    }
}

struct MeetingsScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""

    private var snapshot: Snapshot? { model.data.lists[SourceKind.meeting.rawValue] }
    private var items: [Item] { (snapshot?.items ?? []).filter { $0.matches(query) } }

    var body: some View {
        NavigationStack {
            // Mỗi phút tính lại cuộc họp sắp tới và thời gian còn lại.
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let next = items.filter { $0.timeLeft(now: context.date) != nil }.min { $0.startDate! < $1.startDate! }
                let days = Dictionary(grouping: items, by: \.date).sorted { $0.key < $1.key }
                List {
                    NoticeSection(kind: .meeting)
                    Section {} footer: { StatusLine(kind: .meeting, count: items.isEmpty ? "" : "\(items.count) cuộc họp") }
                    ForEach(days, id: \.key) { day in
                        Section(day.key.isEmpty ? "Chưa rõ ngày" : day.key.dayTitle) {
                            ForEach(Array(day.value.sorted { $0.start < $1.start }.enumerated()), id: \.offset) { _, item in
                                MeetingRow(item: item, isNew: snapshot?.isNew(item, .meeting) ?? false, isNext: item == next, now: context.date)
                            }
                        }
                    }
                    if items.isEmpty { Text(emptyText).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(SourceKind.meeting.label)
            .searchable(text: $query, prompt: "Tìm kiếm")
            .refreshable { await model.checkAll() }
            .topButtons { await model.checkAll() }
        }
    }

    private var emptyText: String {
        if snapshot == nil { return "Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra." }
        return query.isEmpty ? "Danh sách trống." : "Không tìm thấy mục nào."
    }
}

/// Chỉ hiện khi có việc cần người dùng để ý: phải đăng nhập lại hoặc đọc bị lỗi.
struct NoticeSection: View {
    @EnvironmentObject private var model: AppModel
    let kind: SourceKind

    var body: some View {
        let error = model.errors[kind] ?? model.storageError
        if model.data.needsLogin || error != nil {
            Section {
                if model.data.needsLogin {
                    Button { model.openLogin() } label: {
                        Label("Phiên đã hết. Chạm để đăng nhập lại", systemImage: "person.crop.circle.badge.exclamationmark")
                    }
                    .tint(.red)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }
}

/// Dòng nhỏ đầu danh sách: đang làm gì, hoặc có bao nhiêu mục và cập nhật lúc nào.
struct StatusLine: View {
    @EnvironmentObject private var model: AppModel
    let kind: SourceKind
    var busy: String?
    let count: String

    var body: some View {
        HStack(spacing: 6) {
            if let text = busy ?? model.progress {
                ProgressView().controlSize(.small)
                Text(text)
            } else {
                Text([count, model.data.lists[kind.rawValue].map { "Cập nhật \($0.updatedAt.shortVietnamese)" } ?? "Chưa cập nhật"]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// Nút Kiểm tra ngay và Trạng thái trên góc.
private struct TopButtons: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var show = Demo.showStatus
    let busy: Bool
    let refresh: () async -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { Task { await refresh() } } label: { Label("Kiểm tra ngay", systemImage: "arrow.clockwise") }
                        .disabled(busy || model.progress != nil)
                    Button { show = true } label: { Label("Trạng thái", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $show) { StatusScreen() }
    }
}

extension View {
    func topButtons(busy: Bool = false, refresh: @escaping () async -> Void) -> some View {
        modifier(TopButtons(busy: busy, refresh: refresh))
    }
}

private struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.bold()).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .fixedSize()
    }
}

private struct Detail: View {
    let icon: String
    let text: String
    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage: icon).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Một văn bản: chưa xem thì chấm xanh và in đậm, như ứng dụng Mail.
struct DocRow: View {
    let item: Item
    let kind: SourceKind
    let isNew: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(item.unread ? Color.accentColor : .clear).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.no.isEmpty ? "Chưa có số" : item.no)
                        .font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor).lineLimit(1)
                    if isNew { Badge(text: "Mới", color: .red) }
                    if item.isUrgent { Badge(text: item.urgency, color: .orange) }
                    if item.secret { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.red).accessibilityLabel("Mật") }
                    Spacer(minLength: 4)
                    Text(day).font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                Text(item.title).font(.subheadline.weight(item.unread ? .semibold : .regular)).lineLimit(3)
                if !details.isEmpty { Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.unread ? "Chưa xem" : "")
    }

    /// Đúng ngày dùng để xếp: ngày nhận, không có thì ngày ban hành.
    private var day: String {
        String((item.received.isEmpty ? item.issued : item.received).split(separator: " ").first { $0.contains("/") } ?? "")
    }

    private var details: String {
        [item.serial.isEmpty ? "" : "\(SearchField.serial.label(kind)) \(item.serial)", item.from, item.kind, item.signer]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct MeetingRow: View {
    let item: Item
    let isNew: Bool
    let isNext: Bool
    let now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.start).font(.headline.monospacedDigit()).foregroundStyle(isNext ? Color.accentColor : .primary)
                if !item.end.isEmpty { Text(item.end).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            }
            .fixedSize()
            .frame(minWidth: 48, alignment: .trailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.end.isEmpty ? item.start : "\(item.start) đến \(item.end)")
            Capsule().fill(isNext ? Color.accentColor : Color.secondary.opacity(0.35)).frame(width: 4)
            VStack(alignment: .leading, spacing: 5) {
                if isNew || isNext {
                    HStack(spacing: 6) {
                        if isNext, let left = item.timeLeft(now: now) { Badge(text: left, color: .accentColor) }
                        if isNew { Badge(text: "Mới", color: .red) }
                    }
                }
                Text(item.title).font(.body.weight(isNext ? .semibold : .regular))
                Detail(icon: "mappin.and.ellipse", text: item.place)
                Detail(icon: "person", text: item.host)
                Detail(icon: "person.3", text: item.people)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .opacity(item.startDate != nil && item.timeLeft(now: now) == nil ? 0.5 : 1)
        .listRowBackground(isNext ? Color.accentColor.opacity(0.1) : nil)
    }
}

struct StatusScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var reminders = 0
    @State private var notificationsOn = true
    @State private var pending = 0
    @ObservedObject private var keepAlive = KeepAlive.shared

    var body: some View {
        NavigationStack {
            List {
                Section("Thông báo") {
                    LabeledContent("Quyền thông báo", value: notificationsOn ? "Đã bật" : "Đang tắt")
                    LabeledContent("Lịch họp đã đặt nhắc", value: "\(reminders)")
                    if !notificationsOn, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Mở Cài đặt để bật", destination: url)
                    }
                }
                Section {
                    Toggle("Luôn chạy ngầm", isOn: Binding(get: { keepAlive.isOn }, set: { keepAlive.set($0) }))
                    if let problem = keepAlive.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    }
                    ForEach(BackgroundRefresh.blockers(), id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    }
                    LabeledContent("Lượt đang hẹn với iOS", value: "\(pending)")
                } header: { Text("Chạy ngầm") } footer: {
                    Text("Bật: cứ khoảng 15 phút app tự xem văn bản mới, tốn pin hơn. Tắt: iOS tự chọn lúc cho chạy, có thể rất thưa. Cả hai cách đều ngừng nếu bạn vuốt tắt hẳn app.")
                }
                Section {
                    Link("Mở ứng dụng Phím tắt", destination: URL(string: "shortcuts://")!)
                } header: { Text("Kiểm tra theo giờ, ít tốn pin") } footer: {
                    Text("Trong Phím tắt: Tự động hoá > dấu + > Thời gian trong ngày, chọn giờ và Chạy ngay, rồi chọn lệnh Kiểm tra eGov. Dùng cách này thì có thể tắt Luôn chạy ngầm.")
                }
                Section {
                    Button("Tải lại toàn bộ văn bản") {
                        model.reloadEverything()
                        dismiss()
                    }
                } footer: { Text("Bình thường app chỉ tải phần mới và tự tải lại hết mỗi tuần. Dùng khi thấy danh sách thiếu hoặc sai.") }
                Section("Tài khoản") {
                    Button("Mở trang đăng nhập eGov") {
                        dismiss()
                        // Đợi tấm này đóng hẳn rồi mới mở màn hình đăng nhập.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { model.openLogin() }
                    }
                    Button("Xoá dữ liệu", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Xoá dữ liệu trên máy này?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Xoá danh sách và lịch nhắc", role: .destructive) { clear(false) }
                            Button("Xoá tất cả và đăng xuất", role: .destructive) { clear(true) }
                            Button("Huỷ", role: .cancel) {}
                        }
                }
                Section {
                    if let error = model.data.scheduleError {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    }
                    if model.data.runs.isEmpty { Text("Chưa có lượt nào.").foregroundStyle(.secondary) }
                    ForEach(model.data.runs) { run in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(run.start.vietnamese).font(.subheadline.bold())
                            Text([run.kind?.label, run.result, run.end.map { "\(Int($0.timeIntervalSince(run.start))) giây" }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Các lượt chạy nền") } footer: {
                    Text("Chỉ giữ 100 lượt gần nhất.")
                }
            }
            .navigationTitle("Trạng thái")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
            .task { await refresh() }
        }
    }

    private func clear(_ session: Bool) {
        Task {
            await model.clear(includingSession: session)
            await refresh()
        }
    }

    private func refresh() async {
        let center = UNUserNotificationCenter.current()
        notificationsOn = await center.notificationSettings().authorizationStatus == .authorized
        pending = await BackgroundRefresh.pendingCount()
        reminders = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(Reminder.prefix) }.count
    }
}

extension Date {
    var vietnamese: String { formatted(with: "HH:mm:ss dd/MM/yyyy") }

    /// Hôm nay thì chỉ ghi giờ.
    var shortVietnamese: String { formatted(with: EGov.calendar.isDateInToday(self) ? "HH:mm" : "HH:mm dd/MM") }

    func formatted(with format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.timeZone = EGov.timeZone
        f.dateFormat = format
        return f.string(from: self)
    }
}

private extension String {
    /// "2026-01-31" -> "Thứ Bảy, 31/01/2026"
    var dayTitle: String {
        var item = Item()
        item.date = self
        item.start = "12:00"
        return item.startDate?.formatted(with: "EEEE, dd/MM/yyyy") ?? self
    }
}
