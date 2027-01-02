import SwiftUI
import WebKit

/// Toàn bộ văn bản. eGov xếp văn bản chưa xem lên trước, nên phải có hết các trang rồi mới xếp theo ngày được.
/// Lần đầu tải hết (có thể hàng nghìn) và lưu trên máy; các lần sau hiện ngay rồi chỉ tải phần mới.
@MainActor
final class FullList: ObservableObject {
    @Published private(set) var items: [Item] = [] { didSet { version += 1 } }
    /// Đổi mỗi khi danh sách đổi, để biết lúc cần lọc lại.
    private(set) var version = 0
    @Published private(set) var total = 0
    /// Số văn bản đã đọc trong lượt tải đang chạy.
    @Published private(set) var loaded = 0
    /// Ước tính thời gian còn lại của lượt tải hết.
    @Published private(set) var remaining: TimeInterval?
    /// Đang tải hết danh sách (không phải chỉ xem có gì mới).
    @Published private(set) var loadingAll = false
    /// Đã có toàn bộ danh sách.
    @Published private(set) var complete = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var needsLogin = false
    @Published private(set) var term = ""
    @Published private(set) var field = SearchField.all

    let kind: SourceKind
    let reader = Reader()
    private var saved: SavedList?
    /// Đã đối chiếu với eGov từ khi mở app.
    private(set) var synced = false
    /// Người dùng tự bấm tải lại toàn bộ.
    private var forced = false
    private var restored = false
    private var absorbedAt: Date?
    /// Chỗ dở của lượt tải hết bị lỗi giữa chừng, để Thử lại thì tải tiếp.
    private var resume: (sync: ListSync, page: Int)?
    /// Tăng khi xoá dữ liệu hoặc khi có yêu cầu mới, để lượt đang tải dở dừng lại.
    private var epoch = 0
    /// Số danh sách đang tải hết; còn thì không để màn hình tự tắt.
    private static var awake = 0 { didSet { UIApplication.shared.isIdleTimerDisabled = awake > 0 } }

    init(kind: SourceKind) { self.kind = kind }

    var isEmpty: Bool { items.isEmpty && !complete }
    /// Việc đang làm, để hiện khung tải.
    var loadState: LoadState? {
        // Đã có đủ danh sách thì đối chiếu lặng lẽ, vẫn xem được bình thường.
        guard busy, !(complete && term.isEmpty && !forced) else { return nil }
        if !term.isEmpty { return LoadState(title: "Đang tìm trên eGov") }
        guard loadingAll, loaded > 0 else { return LoadState(title: "Đang cập nhật \(kind.label.lowercased())", firstTime: !complete) }
        return LoadState(title: "Đang tải \(kind.label.lowercased())", loaded: loaded, total: total, remaining: remaining, firstTime: !complete)
    }

    /// Hiện danh sách đã lưu từ lần trước.
    func restore() async {
        guard !restored else { return }
        let started = epoch
        let list = await ListStore.shared.load(kind)
        guard !restored, started == epoch else { return }
        restored = true
        guard let list, !complete else { return }
        saved = list
        complete = true
        total = list.items.count
        if term.isEmpty { items = list.items }
    }

    func reset() {
        epoch += 1
        saved = nil; resume = nil; synced = false; restored = true; absorbedAt = nil
        items = []; total = 0; loaded = 0; term = ""; field = .all
        complete = false; error = nil; needsLogin = false
    }

    /// Thêm hoặc thay các văn bản vừa đọc ở lượt kiểm tra, không làm mất chỗ đang cuộn.
    func absorb(_ snapshot: Snapshot?) {
        // Mỗi lượt kiểm tra chỉ gộp một lần, kẻo dấu "chưa xem" cũ hiện lại.
        guard let snapshot, saved != nil, snapshot.updatedAt != absorbedAt else { return }
        absorbedAt = snapshot.updatedAt
        var merger = ItemMerger(kind, saved?.items ?? [])
        merger.add(snapshot.items)
        saved?.items = merger.items.newestFirst
        guard term.isEmpty, let all = saved?.items else { return }
        items = all
        total = max(total, all.count)
    }

    /// Lượt kiểm tra vừa đọc trang đầu của chính danh sách này: khớp tổng số thì khỏi mở eGov lần nữa.
    func catchUp(_ snapshot: Snapshot?) async -> Bool {
        guard !busy, term.isEmpty, let snapshot, let count = snapshot.total, let saved, !saved.isOld() else { return false }
        var sync = ListSync(kind, base: saved.items, gap: saved.gap)
        sync.add(snapshot.items, total: count)
        guard sync.hasEverything else { return false }
        self.saved = SavedList(items: sync.updated, gap: saved.gap, fullAt: saved.fullAt)
        items = self.saved?.items ?? []
        total = items.count
        synced = true
        error = nil
        absorbedAt = snapshot.updatedAt
        await store()
        return true
    }

    /// Mở xem thì eGov tự ghi nhận đã xem; đổi ngay trên danh sách, khỏi tải lại.
    func markViewed(_ item: Item) {
        let id = item.listID(kind)
        func mark(_ list: inout [Item]) {
            guard let i = list.firstIndex(where: { $0.listID(kind) == id }), list[i].unread else { return }
            list[i].unread = false
            list[i].viewed = true
        }
        mark(&items)
        guard var copy = saved else { return }
        mark(&copy.items)
        saved = copy
        Task { await store() }
    }

    private func store(generation: Int? = nil) async {
        guard let saved else { return }
        let current = await ListStore.shared.generation
        await ListStore.shared.save(saved, kind, generation: generation ?? current)
    }

    /// `everything`: tải lại từ đầu dù đã có danh sách. `load` chỉ được thay khi kiểm thử.
    func reload(everything: Bool = false, load: ((WKWebView) -> WKNavigation?)? = nil) async {
        let text = term, field = field
        await run(everything: everything) { [self] in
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
        items = text.isEmpty ? saved?.items ?? [] : []
        total = items.count
        if text.isEmpty, complete { return }
        while busy { try? await Task.sleep(nanoseconds: 200_000_000) }
        guard mine == epoch else { return }
        if text.isEmpty || !opened { return await reload() }
        searched = true
        resume = nil
        await run { [self] in try await reader.search(kind, term: text, field: newField) }
    }

    /// WebView đã mở được danh sách ít nhất một lần.
    private var opened = false

    private func run(everything: Bool = false, _ first: @escaping () async throws -> PageResult) async {
        guard !busy else { return }
        forced = everything
        busy = true
        let started = epoch, isFull = term.isEmpty
        error = nil
        needsLogin = false
        loaded = 0
        remaining = nil
        // Tách khỏi thao tác kéo làm mới, vì SwiftUI có thể huỷ thao tác đó giữa chừng.
        await Task {
            Self.awake += 1
            defer { busy = false; loadingAll = false; remaining = nil; Self.awake -= 1 }
            let generation = await ListStore.shared.generation
            // Có danh sách còn mới thì chỉ đọc phần thay đổi.
            let base = isFull && !everything ? saved.flatMap { $0.isOld() ? nil : $0 } : nil
            var sync = ListSync(kind, base: base?.items ?? [], gap: base?.gap ?? 0)
            var page = 0
            do {
                var result: PageResult
                if isFull, base == nil, !everything, let resume, !searched {
                    (sync, page) = resume
                    self.resume = nil
                    result = try await next(page)
                } else {
                    resume = nil
                    result = try await first()
                }
                opened = true
                let begin = Date(), already = sync.pages.items.count
                while true {
                    guard started == epoch else { return }
                    sync.add(result.items ?? [], total: result.total)
                    page = result.page ?? 1
                    loaded = sync.pages.items.count
                    total = sync.total
                    if isFull, sync.isUpToDate {
                        saved = SavedList(items: sync.updated, gap: base?.gap ?? 0, fullAt: base?.fullAt ?? Date())
                        break
                    }
                    if isFull { loadingAll = base == nil || sync.pageCount >= 3 }
                    // Đã có danh sách đầy đủ thì giữ nguyên trên màn hình tới khi tải xong bản mới.
                    if !isFull || !complete { items = sync.pages.items.newestFirst }
                    guard result.hasNext == true else {
                        if isFull { saved = SavedList(items: sync.pages.items.newestFirst, gap: total - loaded, fullAt: Date()) }
                        break
                    }
                    let done = loaded - already
                    if sync.pageCount >= 3, done > 200 {
                        remaining = Date().timeIntervalSince(begin) / Double(done - 200) * Double(total - loaded)
                    }
                    result = try await next(page)
                }
                guard isFull, let all = saved?.items else { return }
                items = all
                total = all.count
                complete = true
                synced = true
                restored = true
                await store(generation: generation)
            } catch {
                guard started == epoch else { return }
                if isFull, base == nil, page > 0 { resume = (sync, page) }
                if case ReadError.needLogin = error { needsLogin = true; resume = nil }
                self.error = page > 0 && resume != nil
                    ? "Bị gián đoạn khi đã tải \(loaded.grouped) / \(total.grouped). Bấm Thử lại để tải tiếp."
                    : error.localizedDescription
            }
        }.value
    }

    /// Mạng chập chờn hoặc vừa rời app rồi quay lại thì thử thêm vài lần trước khi báo lỗi.
    private func next(_ page: Int) async throws -> PageResult {
        for _ in 0..<2 {
            do { return try await reader.nextPage(kind, after: page) } catch ReadError.timeout { continue }
        }
        return try await reader.nextPage(kind, after: page)
    }

    #if DEBUG
    func showLoadingDemo() {
        busy = true; loadingAll = true; loaded = 2400; total = 6800; remaining = 72
    }
    #endif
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
    @State private var filter = DocFilter.all
    /// nil khi chưa lọc xong lần đầu.
    @State private var shown: ShownDocs?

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

    /// Những gì làm kết quả lọc thay đổi.
    private struct ShownKey: Equatable {
        var version: Int, savedAt: Date?, query: String, term: String, field: SearchField, filter: DocFilter
    }

    private func refilter() async {
        // Đang gõ thì đợi ngừng tay một chút.
        if isTyping { try? await Task.sleep(nanoseconds: 150_000_000) }
        guard !Task.isCancelled else { return }
        // Trong lúc đợi eGov thì hiện ngay các văn bản đã lưu.
        let fromSnapshot = list.isEmpty && list.term.isEmpty
        let source = fromSnapshot ? snapshot?.items ?? [] : list.items
        let query = isTyping ? query : nil, field = field, filter = filter
        let result = await Task.detached(priority: .userInitiated) {
            ShownDocs(fromSnapshot ? source.newestFirst : source, query: query, field: field, filter: filter)
        }.value
        if !Task.isCancelled { shown = result }
    }

    var body: some View {
        let items = shown?.items ?? []
        NavigationStack(path: $path) {
            List {
                NoticeSection(kind: kind)
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassGroup {
                                HStack(spacing: 8) {
                                    chip("Tất cả", shown?.all ?? 0, .all)
                                    chip("Chưa xem", shown?.unread ?? 0, .unread)
                                    // Văn bản đi trên eGov không có cột cấp độ.
                                    if (shown?.urgent ?? 0) > 0 || filter == .urgent { chip("Khẩn", shown?.urgent ?? 0, .urgent) }
                                }
                                // Chừa chỗ cho viền và bóng của kính, không thì bị cắt.
                                .padding(.vertical, 6).padding(.horizontal, 2)
                            }
                        }
                        .showsGlassShadow()
                        if list.loadingAll {
                            LoadingBar(loaded: list.loaded, total: list.total, remaining: list.remaining)
                        } else {
                            StatusLine(kind: kind, busy: list.busy ? (list.term.isEmpty ? "Đang xem có gì mới…" : "Đang tìm trên eGov…") : nil,
                                       count: list.term.isEmpty ? "" : "Kết quả tìm “\(list.term)” trên eGov")
                        }
                    }
                    .listRowSeparator(.hidden)
                    if isTyping, canSearchServer {
                        Button { search() } label: { Label("Tìm “\(query)” trên eGov", systemImage: "magnifyingglass") }
                    }
                    if let error = list.error {
                        Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                        if list.needsLogin { Button("Đăng nhập eGov") { model.openLogin() } }
                        Button("Thử lại") { Task { await list.reload() } }
                    } else if let shown, shown.items.isEmpty, !list.busy {
                        Text(emptyText(shown.all == 0)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        NavigationLink(value: DocumentPage(item: item, kind: kind)) {
                            DocRow(item: item, kind: kind, isNew: snapshot?.isNew(item, kind) ?? false)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // Trang eGov chạy ngầm phải nằm dưới một lớp nền kín, không thì lộ ra khi danh sách ngắn.
            .background {
                ZStack {
                    ReaderHost(reader: list.reader).accessibilityHidden(true)
                    Color(.systemBackground).ignoresSafeArea()
                }
            }
            .navigationTitle(kind.label)
            .searchable(text: $query, prompt: "Trích yếu, \(SearchField.serial.label(kind).lowercased()), số ký hiệu")
            .searchScopes($field) { ForEach(SearchField.allCases) { Text($0.label(kind)).tag($0) } }
            .onSubmit(of: .search) { search() }
            .onChange(of: query) { if $0.isEmpty, !list.term.isEmpty { Task { await list.search("", field) } } }
            .refreshable { await refresh() }
            .task(id: model.lastCheck) { await checked() }
            .task(id: ShownKey(version: list.version, savedAt: snapshot?.updatedAt, query: query, term: list.term, field: field, filter: filter)) {
                await refilter()
            }
            .onChange(of: list.loadState) { model.loading[kind] = $0 }
            // Đang đọc văn bản thì không phủ khung tải lên.
            .onChange(of: path) { model.reading[kind] = !$0.isEmpty }
            .onChange(of: model.clearCount) { _ in list.reset() }
            .onChange(of: model.reloadCount) { _ in Task { await list.reload(everything: true) } }
            .topButtons(busy: list.busy) { await refresh() }
            .onAppear {
                #if DEBUG
                if Demo.showLoading { list.showLoadingDemo() }
                if Demo.showShort {
                    // Trang ngầm tô đỏ: ảnh chụp mà thấy đỏ là bị lộ.
                    list.reader.webView.loadHTMLString("<body style='background:red'>", baseURL: nil)
                    filter = .urgent
                }
                #endif
                if Demo.detailHTML != nil, path.isEmpty, let first = snapshot?.items.first { path = [DocumentPage(item: first, kind: kind)] }
            }
            .navigationDestination(for: DocumentPage.self) { page in
                DocumentScreen(page: page) { list.markViewed(page.item) }
            }
        }
    }

    private func chip(_ title: String, _ count: Int, _ value: DocFilter) -> some View {
        let on = filter == value
        return Button { withAnimation(.snappy) { filter = value } } label: {
            Text("\(title) \(Text(count.grouped).monospacedDigit())")
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassChip(on: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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
        if !AppModel.shared.demo { await list.restore() }
        guard model.lastCheck != nil else { return }
        if list.synced, list.error == nil { return list.absorb(snapshot) }
        if await !list.catchUp(snapshot) { await list.reload() }
    }
}
