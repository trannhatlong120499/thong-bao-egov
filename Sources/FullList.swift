import SwiftUI
import WebKit

/// Toàn bộ văn bản. eGov xếp văn bản chưa xem lên trước, nên phải tải hết các trang rồi mới xếp theo ngày được.
/// Dùng một WebView riêng, chỉ giữ trong bộ nhớ.
@MainActor
final class FullList: ObservableObject {
    @Published private(set) var items: [Item] = []
    @Published private(set) var total = 0
    /// Số văn bản đã đọc trong lượt tải đang chạy.
    @Published private(set) var loaded = 0
    /// Đã tải đủ toàn bộ danh sách (không tính lúc đang tìm trên eGov).
    @Published private(set) var complete = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var needsLogin = false
    @Published private(set) var term = ""
    @Published private(set) var field = SearchField.all

    let kind: SourceKind
    let reader = Reader()
    /// Danh sách đầy đủ, để hiện lại ngay khi bỏ tìm.
    private var full: [Item] = []
    /// Tăng khi xoá dữ liệu hoặc khi có yêu cầu mới, để lượt đang tải dở dừng lại.
    private var epoch = 0

    init(kind: SourceKind) { self.kind = kind }

    var isEmpty: Bool { items.isEmpty && !complete }

    func reset() {
        epoch += 1
        items = []; full = []; total = 0; loaded = 0; term = ""; field = .all
        complete = false; error = nil; needsLogin = false
    }

    /// Thêm hoặc thay các văn bản vừa đọc ở lượt kiểm tra, không làm mất chỗ đang cuộn.
    func absorb(_ latest: [Item]) {
        guard complete else { return }
        full = merged(full, latest)
        guard term.isEmpty else { return }
        items = full
        total = max(total, items.count)
    }

    /// Mở xem thì eGov tự ghi nhận đã xem; đổi ngay trên danh sách, khỏi tải lại.
    func markViewed(_ item: Item) {
        func mark(_ list: inout [Item]) {
            for i in list.indices where list[i].listID(kind) == item.listID(kind) { list[i].unread = false; list[i].viewed = true }
        }
        mark(&items)
        mark(&full)
    }

    private func merged(_ old: [Item], _ more: [Item]) -> [Item] {
        var result = old
        var index: [String: Int] = [:]
        for (i, item) in result.enumerated() { index[item.listID(kind)] = i }
        for item in more {
            // Danh sách thay đổi trong lúc lật trang thì có dòng bị lặp.
            if let i = index[item.listID(kind)] { result[i] = item } else {
                index[item.listID(kind)] = result.count
                result.append(item)
            }
        }
        return result.newestFirst
    }

    /// `load` chỉ được thay khi kiểm thử.
    func reload(load: ((WKWebView) -> WKNavigation?)? = nil) async {
        let text = term, field = field
        await run { [self] in
            // Trang web còn nhớ từ khoá cũ thì xoá đi trước khi đọc toàn bộ.
            let first = try await reader.firstPage(kind, load: load)
            if !text.isEmpty { return try await reader.search(kind, term: text, field: field) }
            guard searched else { return first }
            let all = try await reader.search(kind, term: "")
            searched = false
            return all
        }
    }

    /// WebView đang giữ một từ khoá tìm.
    private var searched = false

    /// Tìm bằng ô tìm kiếm của eGov. Bỏ tìm thì hiện lại ngay danh sách đầy đủ.
    func search(_ text: String, _ newField: SearchField) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != term || (newField != field && !text.isEmpty) else { return }
        epoch += 1
        let mine = epoch
        term = text
        field = newField
        error = nil
        items = text.isEmpty ? full : []
        total = items.count
        if text.isEmpty, complete { return }
        while busy { try? await Task.sleep(nanoseconds: 200_000_000) }
        guard mine == epoch else { return }
        if text.isEmpty || !opened { return await reload() }
        searched = true
        await run { [self] in try await reader.search(kind, term: text, field: newField) }
    }

    /// WebView đã mở được danh sách ít nhất một lần.
    private var opened = false

    private func run(_ first: @escaping () async throws -> PageResult) async {
        guard !busy else { return }
        busy = true
        let started = epoch, isFull = term.isEmpty
        // Đang có danh sách đầy đủ thì giữ nguyên trên màn hình tới khi tải xong bản mới.
        let hold = isFull && complete
        error = nil
        needsLogin = false
        loaded = 0
        // Tách khỏi thao tác kéo làm mới, vì SwiftUI có thể huỷ thao tác đó giữa chừng.
        await Task {
            defer { busy = false }
            do {
                var got: [Item] = []
                // Có văn bản đổi chỗ giữa lúc lật trang thì có thể sót: thiếu thì đọc thêm một lượt.
                for pass in 0..<2 {
                    var result = pass == 0 ? try await first() : try await reader.firstPage(kind)
                    opened = true
                    while true {
                        guard started == epoch else { return }
                        got = merged(got, result.items ?? [])
                        loaded = got.count
                        if !hold { items = got }
                        total = max(result.total ?? 0, got.count)
                        guard result.hasNext == true else { break }
                        result = try await reader.nextPage(kind, after: result.page ?? 1)
                    }
                    if !isFull || got.count >= total { break }
                }
                items = got
                if isFull { full = got; complete = true }
            } catch {
                guard started == epoch else { return }
                if case ReadError.needLogin = error { needsLogin = true }
                self.error = error.localizedDescription
            }
        }.value
    }
}

extension Item {
    func listID(_ kind: SourceKind) -> String { link.isEmpty ? key(kind) : link }
}

/// Tab Văn bản đến / Văn bản đi: mặc định là toàn bộ văn bản, đã xem lẫn chưa xem, mới nhất trước.
struct DocumentsScreen: View {
    @EnvironmentObject private var model: AppModel
    let kind: SourceKind
    @StateObject private var list: FullList
    @State private var query = ""
    @State private var path: [DocumentPage] = []
    @State private var field = SearchField.all
    @State private var filter = Filter.all

    private enum Filter { case all, unread, urgent }

    init(kind: SourceKind) {
        self.kind = kind
        _list = StateObject(wrappedValue: FullList(kind: kind))
    }

    private var snapshot: Snapshot? { model.data.lists[kind.rawValue] }

    /// Có đủ danh sách thì lọc ngay trên máy. Riêng số đến không có trong bảng của eGov nên cần nhờ eGov tìm.
    private var canSearchServer: Bool { !list.complete || kind == .docIn }

    /// Chữ đang gõ chưa bấm Tìm: lọc trong phần đã tải.
    private var isTyping: Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && (text != list.term || field != list.field)
    }

    /// Chưa tính nút lọc Chưa xem / Khẩn.
    private var found: [Item] {
        // Trong lúc đợi eGov thì hiện ngay các văn bản đã lưu.
        let all = list.isEmpty && list.term.isEmpty ? (snapshot?.items ?? []).newestFirst : list.items
        return isTyping ? all.filter { $0.matches(query, field: field) } : all
    }

    var body: some View {
        let found = found
        let unread = found.filter(\.unread), urgent = found.filter(\.isUrgent)
        let items = filter == .unread ? unread : filter == .urgent ? urgent : found
        NavigationStack(path: $path) {
            List {
                NoticeSection(kind: kind)
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                chip("Tất cả", found.count, .all)
                                chip("Chưa xem", unread.count, .unread)
                                // Văn bản đi trên eGov không có cột cấp độ.
                                if !urgent.isEmpty || filter == .urgent { chip("Khẩn", urgent.count, .urgent) }
                            }
                        }
                        StatusLine(kind: kind, busy: busyText, count: list.term.isEmpty ? "" : "Kết quả tìm “\(list.term)” trên eGov")
                    }
                    .listRowSeparator(.hidden)
                    if isTyping, canSearchServer {
                        Button { search() } label: { Label("Tìm “\(query)” trên eGov", systemImage: "magnifyingglass") }
                    }
                    if let error = list.error {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                        if list.needsLogin { Button("Đăng nhập eGov") { model.openLogin() } }
                        Button("Thử lại") { Task { await list.reload() } }
                    } else if items.isEmpty, !list.busy {
                        Text(emptyText(found.isEmpty)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        NavigationLink(value: DocumentPage(item: item, kind: kind)) {
                            DocRow(item: item, kind: kind, isNew: snapshot?.isNew(item, kind) ?? false)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .background(ReaderHost(reader: list.reader).accessibilityHidden(true))
            .navigationTitle(kind.label)
            .searchable(text: $query, prompt: "Trích yếu, \(SearchField.serial.label(kind).lowercased()), số ký hiệu")
            .searchScopes($field) { ForEach(SearchField.allCases) { Text($0.label(kind)).tag($0) } }
            .onSubmit(of: .search) { search() }
            .onChange(of: query) { if $0.isEmpty, !list.term.isEmpty { Task { await list.search("", field) } } }
            .refreshable { await refresh() }
            .task(id: model.lastCheck) { await checked() }
            .topButtons(busy: list.busy) { await refresh() }
            .onAppear {
                if Demo.detailHTML != nil, path.isEmpty, let first = snapshot?.items.first { path = [DocumentPage(item: first, kind: kind)] }
            }
            .navigationDestination(for: DocumentPage.self) { page in
                DocumentScreen(page: page) { list.markViewed(page.item) }
            }
        }
    }

    private func chip(_ title: String, _ count: Int, _ value: Filter) -> some View {
        let on = filter == value
        return Button { filter = value } label: {
            Text("\(title) \(Text("\(count)").monospacedDigit())")
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? Color.accentColor : Color(.secondarySystemBackground), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var busyText: String? {
        guard list.busy else { return nil }
        return list.loaded > 0 ? "Đang tải \(list.loaded) / \(list.total) để xếp theo ngày…" : "Đang tải từ eGov…"
    }

    private func emptyText(_ nothingFound: Bool) -> String {
        if !nothingFound { return filter == .unread ? "Đã xem hết." : "Không có văn bản khẩn." }
        if isTyping { return "Không thấy văn bản nào khớp." }
        if list.isEmpty, list.term.isEmpty {
            return model.progress != nil ? "Kiểm tra xong sẽ tải toàn bộ văn bản." : "Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra."
        }
        return "Không có văn bản nào."
    }

    private func refresh() async {
        await model.checkAll()
        if !model.data.needsLogin { await list.reload() }
    }

    private func search() { if canSearchServer { Task { await list.search(query, field) } } }

    private func checked() async {
        guard model.lastCheck != nil else { return list.reset() }
        if !list.complete || list.error != nil { await list.reload() } else { list.absorb(snapshot?.items ?? []) }
    }
}
