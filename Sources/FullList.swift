import SwiftUI

struct FullListPage: Hashable {
    var kind: SourceKind
    var term = ""
    var field = SearchField.all
}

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
    private var page = 0
    private var term: String
    private var field: SearchField
    private var keys = Set<String>()

    init(_ page: FullListPage) {
        kind = page.kind
        term = page.term.trimmingCharacters(in: .whitespacesAndNewlines)
        field = page.field
    }

    func reload() async {
        await run(reset: true) { [self] in
            var result = try await reader.firstPage(kind)
            if !term.isEmpty { result = try await reader.search(kind, term: term, field: field) }
            return result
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
    }

    private func run(reset: Bool, _ work: @escaping () async throws -> PageResult) async {
        guard !busy else { return }
        busy = true
        error = nil
        needsLogin = false
        // Tách khỏi thao tác kéo làm mới, vì SwiftUI có thể huỷ thao tác đó giữa chừng.
        await Task {
            do {
                let result = try await work()
                if reset { items = []; keys = [] }
                for item in result.items ?? [] {
                    // Có văn bản mới chen vào thì các trang sau bị lặp dòng.
                    if keys.insert(item.link.isEmpty ? item.key(kind) : item.link).inserted { items.append(item) }
                }
                items = items.newestFirst
                page = result.page ?? 1
                total = result.total ?? items.count
                hasNext = result.hasNext ?? false
            } catch {
                if case ReadError.needLogin = error { needsLogin = true }
                self.error = error.localizedDescription
            }
            busy = false
        }.value
    }
}

struct FullListScreen: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var list: FullList
    @State private var query: String
    @State private var field: SearchField

    init(page: FullListPage) {
        _list = StateObject(wrappedValue: FullList(page))
        _query = State(initialValue: page.term)
        _field = State(initialValue: page.field)
    }

    var body: some View {
        List {
            Section {
                ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                    NavigationLink(value: DocumentPage(title: item.no, url: item.documentURL ?? list.kind.url)) {
                        DocRow(item: item, isNew: false)
                    }
                    .onAppear { if index == list.items.count - 1 { Task { await list.loadMore() } } }
                }
            } header: {
                if !list.items.isEmpty { Text("Đã tải \(list.items.count) / \(max(list.total, list.items.count))") }
            }
            Section { status }
        }
        .background(ReaderHost(reader: list.reader).accessibilityHidden(true))
        .navigationTitle("Toàn bộ \(list.kind.label.lowercased())")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm trên toàn bộ, bấm Tìm")
        .searchScopes($field) { ForEach(SearchField.allCases) { Text($0.label(list.kind)).tag($0) } }
        .onSubmit(of: .search) { Task { await list.search(query, field) } }
        .onChange(of: query) { if $0.isEmpty { Task { await list.search("", field) } } }
        .onChange(of: field) { new in if !query.isEmpty { Task { await list.search(query, new) } } }
        .refreshable { await list.reload() }
        .task { if list.items.isEmpty { await list.reload() } }
    }

    @ViewBuilder private var status: some View {
        if list.busy {
            HStack { ProgressView(); Text("Đang tải từ eGov…").foregroundStyle(.secondary) }
        } else if let error = list.error {
            Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            if list.needsLogin { Button("Đăng nhập eGov") { model.openLogin() } }
            Button("Thử lại") { Task { await list.reload() } }
        } else if list.hasNext {
            Button("Tải thêm") { Task { await list.loadMore() } }
        } else {
            Text(list.items.isEmpty ? "Không có văn bản nào." : "Đã hết danh sách.").foregroundStyle(.secondary)
        }
    }
}
