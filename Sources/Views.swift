import SwiftUI
import UserNotifications

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = true
    @State private var checkAfterLogin = false

    var body: some View {
        ZStack {
            ReaderHost(reader: model.reader).accessibilityHidden(true)
            TabView(selection: $model.tab) {
                ForEach(SourceKind.allCases) { kind in
                    ListScreen(kind: kind)
                        .tabItem { Label(kind.label, systemImage: kind.icon) }
                        .tag(kind)
                }
            }
            .background(Color(.systemBackground).ignoresSafeArea())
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

struct ListScreen: View {
    @EnvironmentObject private var model: AppModel
    let kind: SourceKind
    @State private var query = ""
    @State private var field = SearchField.all
    @State private var path = NavigationPath()
    @State private var showStatus = false

    private var snapshot: Snapshot? { model.data.lists[kind.rawValue] }
    private var items: [Item] {
        let found = (snapshot?.items ?? []).filter { $0.matches(query, field: field) }
        return kind == .meeting ? found : found.newestFirst
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                header
                if kind == .meeting { meetings } else {
                    Section {
                        rows(items) { item, isNew in
                            NavigationLink(value: DocumentPage(title: item.no, url: item.documentURL ?? kind.url)) {
                                DocRow(item: item, isNew: isNew)
                            }
                        }
                    }
                }
                if items.isEmpty {
                    Text(emptyText).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(kind.label)
            .searchable(text: $query, prompt: kind == .meeting ? "Tìm kiếm" : "Trích yếu, \(SearchField.serial.label(kind).lowercased()), số ký hiệu")
            .searchScopes($field) {
                if kind != .meeting { ForEach(SearchField.allCases) { Text($0.label(kind)).tag($0) } }
            }
            .onSubmit(of: .search) {
                if kind != .meeting, !query.isEmpty { path.append(FullListPage(kind: kind, term: query, field: field)) }
            }
            .refreshable { await model.checkAll() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showStatus = true } label: { Label("Trạng thái", systemImage: "gearshape") }
                }
            }
            .navigationDestination(for: DocumentPage.self) { DocumentScreen(page: $0) }
            .navigationDestination(for: FullListPage.self) { FullListScreen(page: $0) }
            .sheet(isPresented: $showStatus) { StatusScreen() }
        }
    }

    private var emptyText: String {
        if snapshot == nil { return "Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra." }
        return query.isEmpty ? "Danh sách trống." : "Không tìm thấy mục nào."
    }

    private var header: some View {
        Section {
            if model.data.needsLogin {
                Button { model.openLogin() } label: {
                    Label("Cần đăng nhập eGov", systemImage: "person.crop.circle.badge.exclamationmark")
                }
                .tint(.red)
            }
            if kind != .meeting {
                NavigationLink(value: FullListPage(kind: kind, term: query, field: field)) {
                    Label(query.isEmpty ? "Xem toàn bộ \(kind.label.lowercased())" : "Tìm “\(query)” trên toàn bộ",
                          systemImage: query.isEmpty ? "list.bullet.rectangle" : "magnifyingglass")
                }
            }
            Button { Task { await model.checkAll() } } label: {
                HStack {
                    Label(model.progress ?? "Kiểm tra ngay", systemImage: "arrow.clockwise")
                    if model.progress != nil { Spacer(); ProgressView() }
                }
            }
            .disabled(model.progress != nil)
            if let error = model.errors[kind] ?? model.storageError {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("Cập nhật gần nhất: \(snapshot.map { $0.updatedAt.vietnamese } ?? "chưa có")")
        }
    }

    @ViewBuilder private var meetings: some View {
        let days = Dictionary(grouping: items, by: \.date).sorted { $0.key < $1.key }
        ForEach(days, id: \.key) { day in
            Section(day.key.isEmpty ? "Chưa rõ ngày" : day.key.dayTitle) {
                rows(day.value.sorted { $0.start < $1.start }) { MeetingRow(item: $0, isNew: $1) }
            }
        }
    }

    private func rows<Row: View>(_ items: [Item], @ViewBuilder row: @escaping (Item, Bool) -> Row) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            row(item, snapshot?.isNew(item, kind) ?? false)
        }
    }
}

private struct NewBadge: View {
    var body: some View {
        Text("Mới").font(.caption2.bold()).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.red, in: Capsule())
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

struct DocRow: View {
    let item: Item
    let isNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.no.isEmpty ? "Chưa có số" : item.no).font(.headline)
                Spacer()
                if item.secret { Image(systemName: "lock.fill").foregroundStyle(.red).accessibilityLabel("Mật") }
                if item.unread { Text("Chưa xem").font(.caption2.bold()).foregroundStyle(.blue) }
                if isNew { NewBadge() }
            }
            Text(item.title).font(.subheadline)
            Detail(icon: "number", text: item.serial.isEmpty ? "" : "Số đi/đến: \(item.serial)")
            Detail(icon: "building.2", text: item.from)
            Detail(icon: "signature", text: [item.kind, item.signer].filter { !$0.isEmpty }.joined(separator: " · "))
            Detail(icon: "calendar", text: dates)
            if !["", "thường", "bình thường"].contains(item.urgency.lowercased()) {
                Text(item.urgency).font(.caption.bold()).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }

    private var dates: String {
        [item.issued.isEmpty ? "" : "Ban hành \(item.issued)", item.received.isEmpty ? "" : "Nhận \(item.received)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct MeetingRow: View {
    let item: Item
    let isNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.end.isEmpty ? item.start : "\(item.start) – \(item.end)").font(.headline)
                Spacer()
                if isNew { NewBadge() }
            }
            Text(item.title).font(.subheadline)
            Detail(icon: "mappin.and.ellipse", text: item.place)
            Detail(icon: "person", text: item.host)
            Detail(icon: "person.3", text: item.people)
        }
        .padding(.vertical, 2)
        .opacity((item.startDate ?? .distantFuture) < Date() ? 0.5 : 1)
    }
}

struct StatusScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var reminders = 0
    @State private var notificationsOn = true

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
                    Text("iOS tự quyết định khi nào cho chạy nền. Vuốt tắt hẳn app thì iOS ngừng chạy nền cho tới khi bạn mở lại.")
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
        reminders = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(Reminder.prefix) }.count
    }
}

extension Date {
    var vietnamese: String { formatted(with: "HH:mm:ss dd/MM/yyyy") }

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
