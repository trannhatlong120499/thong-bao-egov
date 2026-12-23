import SwiftUI

struct FullListPage: Hashable {
    var kind: SourceKind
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
    private var term = ""
    private var keys = Set<String>()

    init(kind: SourceKind) { self.kind = kind }

    func reload() async {
        await run(reset: true) { [self] in
            var result = try await reader.firstPage(kind)
            if !term.isEmpty { result = try await reader.search(kind, term: term) }
            return result
        }
    }

    func loadMore() async {
        guard hasNext, error == nil else { return }
        await run(reset: false) { [self] in try await reader.nextPage(kind, after: page) }
    }

    /// Tìm trên toàn bộ văn bản bằng ô tìm kiếm của eGov.
    func search(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != term, !busy else { return }
        term = text
        if page == 0 { return await reload() }
        await run(reset: true) { [self] in try await reader.search(kind, term: text) }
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
    @State private var query = ""

    init(kind: SourceKind) { _list = StateObject(wrappedValue: FullList(kind: kind)) }

    var body: some View {
        List {
            Section {
                ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                    NavigationLink(value: DocumentPage(title: item.no, url: item.documentURL ?? list.kind.allURL)) {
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
        .onSubmit(of: .search) { Task { await list.search(query) } }
        .onChange(of: query) { if $0.isEmpty { Task { await list.search("") } } }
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
