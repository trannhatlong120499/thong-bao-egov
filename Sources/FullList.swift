import SwiftUI

/// Toàn bộ văn bản, tải dần từng trang của eGov bằng một WebView riêng. Chỉ giữ trong bộ nhớ.
@MainActor
final class FullList: ObservableObject {
    @Published private(set) var items: [Item] = []
    @Published private(set) var total = 0
    @Published private(set) var hasNext = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var needsLogin = false

    let kind: SourceKind
    let reader = Reader()
    /// Trang cuối đã tải; 0 là chưa tải lần nào.
    private(set) var page = 0
    @Published private(set) var term = ""
    @Published private(set) var field = SearchField.all
    /// Tăng khi xoá dữ liệu, để kết quả đang tải dở không hiện lại.
    private var epoch = 0

    init(kind: SourceKind) { self.kind = kind }

    func reset() {
        epoch += 1
        items = []; total = 0; page = 0; term = ""; field = .all
        hasNext = false; error = nil; needsLogin = false
    }

    /// Thêm hoặc thay các văn bản vừa đọc ở lượt kiểm tra, không làm mất chỗ đang cuộn.
    func absorb(_ latest: [Item]) {
        guard page > 0, term.isEmpty else { return }
        add(latest)
        total = max(total, items.count)
    }

    private func add(_ more: [Item]) {
        var merged = items
        var index: [String: Int] = [:]
        for (i, item) in merged.enumerated() { index[item.listID(kind)] = i }
        for item in more {
            // Có văn bản mới chen vào thì các trang sau bị lặp dòng.
            if let i = index[item.listID(kind)] { merged[i] = item } else {
                index[item.listID(kind)] = merged.count
                merged.append(item)
            }
        }
        items = merged.newestFirst
    }

    func reload() async {
        await run(reset: true) { [self] in
            var result = try await reader.firstPage(kind)
            if !term.isEmpty { result = try await reader.search(kind, term: term, field: field) }
            return result
        }
        await loadPastUnread()
    }

    /// Phòng khi eGov vẫn đưa hết văn bản chưa xem lên trước dù đã sắp theo ngày: tải tiếp tới khi gặp
    /// văn bản đã xem để xếp chung theo ngày. Tối đa 10 trang.
    private func loadPastUnread() async {
        let started = epoch, text = term
        while started == epoch, text == term, page < 10, hasNext, error == nil, !busy,
              kind == .docIn, items.allSatisfy(\.unread) {
            let before = page
            await loadMore()
            if page == before { return }
        }
    }

    func loadMore() async {
        guard hasNext, error == nil else { return }
        await run(reset: false) { [self] in try await reader.nextPage(kind, after: page) }
    }

    /// Tìm trên toàn bộ văn bản bằng ô tìm kiếm của eGov.
    func search(_ text: String, _ newField: SearchField) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while busy { try? await Task.sleep(nanoseconds: 200_000_000) }
        guard text != term || (newField != field && !text.isEmpty) else { return }
        term = text
        field = newField
        if page == 0 { return await reload() }
        await run(reset: true) { [self] in try await reader.search(kind, term: text, field: newField) }
        await loadPastUnread()
    }

    private func run(reset: Bool, _ work: @escaping () async throws -> PageResult) async {
        guard !busy else { return }
        busy = true
        let started = epoch
        error = nil
        needsLogin = false
        // Tách khỏi thao tác kéo làm mới, vì SwiftUI có thể huỷ thao tác đó giữa chừng.
        await Task {
            do {
                let result = try await work()
                guard started == epoch else { busy = false; return }
                if reset { items = [] }
                add(result.items ?? [])
                page = result.page ?? 1
                total = result.total ?? items.count
                hasNext = result.hasNext ?? false
            } catch {
                guard started == epoch else { busy = false; return }
                if case ReadError.needLogin = error { needsLogin = true }
                self.error = error.localizedDescription
            }
            busy = false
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

    init(kind: SourceKind) {
        self.kind = kind
        _list = StateObject(wrappedValue: FullList(kind: kind))
    }

    private var snapshot: Snapshot? { model.data.lists[kind.rawValue] }

    /// Chữ đang gõ chưa bấm Tìm: lọc tạm trong phần đã tải.
    private var isTyping: Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && (text != list.term || field != list.field)
    }

    private var items: [Item] {
        // Trong lúc đợi eGov thì hiện ngay các văn bản đã lưu.
        let all = list.page == 0 ? (snapshot?.items ?? []).newestFirst : list.items
        return isTyping ? all.filter { $0.matches(query, field: field) } : all
    }

    var body: some View {
        let items = items
        NavigationStack(path: $path) {
            List {
                CheckSection(kind: kind)
                Section {
                    if isTyping {
                        Button { search() } label: { Label("Tìm “\(query)” trên toàn bộ văn bản", systemImage: "magnifyingglass") }
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        NavigationLink(value: DocumentPage(item: item, kind: kind)) {
                            DocRow(item: item, isNew: snapshot?.isNew(item, kind) ?? false)
                        }
                        .onAppear {
                            if index == items.count - 1, !isTyping { Task { await list.loadMore() } }
                        }
                    }
                } header: {
                    if list.page > 0 {
                        Text((list.term.isEmpty ? "Tất cả văn bản" : "Kết quả tìm “\(list.term)”")
                             + ": đã tải \(list.items.count) / \(max(list.total, list.items.count))")
                    }
                }
                Section { status(items.isEmpty) }
            }
            .background(ReaderHost(reader: list.reader).accessibilityHidden(true))
            .navigationTitle(kind.label)
            .searchable(text: $query, prompt: "Trích yếu, \(SearchField.serial.label(kind).lowercased()), số ký hiệu")
            .searchScopes($field) { ForEach(SearchField.allCases) { Text($0.label(kind)).tag($0) } }
            .onSubmit(of: .search) { search() }
            .onChange(of: query) { if $0.isEmpty, !list.term.isEmpty { Task { await list.search("", field) } } }
            .refreshable {
                await model.checkAll()
                if !model.data.needsLogin { await list.reload() }
            }
            .task(id: model.lastCheck) { await checked() }
            .statusButton()
            .onAppear {
                if Demo.detailHTML != nil, path.isEmpty, let first = snapshot?.items.first { path = [DocumentPage(item: first, kind: kind)] }
            }
            .navigationDestination(for: DocumentPage.self) { DocumentScreen(page: $0) }
        }
    }

    private func search() { Task { await list.search(query, field) } }

    private func checked() async {
        guard model.lastCheck != nil else { return list.reset() }
        if list.page == 0 || list.error != nil { await list.reload() } else { list.absorb(snapshot?.items ?? []) }
    }

    @ViewBuilder private func status(_ isEmpty: Bool) -> some View {
        if list.busy {
            HStack { ProgressView(); Text("Đang tải từ eGov…").foregroundStyle(.secondary) }
        } else if let error = list.error {
            Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            if list.needsLogin { Button("Đăng nhập eGov") { model.openLogin() } }
            Button("Thử lại") { Task { await list.reload() } }
        } else if list.page == 0 {
            if model.progress != nil {
                Text("Kiểm tra xong sẽ tải toàn bộ văn bản.").foregroundStyle(.secondary)
            } else if isEmpty {
                Text("Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra.").foregroundStyle(.secondary)
            }
        } else if isTyping {
            if isEmpty { Text("Chưa thấy trong phần đã tải. Bấm Tìm để tìm trên toàn bộ.").foregroundStyle(.secondary) }
        } else if list.hasNext {
            Button("Tải thêm") { Task { await list.loadMore() } }
        } else {
            Text(isEmpty ? "Không có văn bản nào." : "Đã hết danh sách.").foregroundStyle(.secondary)
        }
    }
}
