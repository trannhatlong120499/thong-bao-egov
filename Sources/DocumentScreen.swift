import PDFKit
import QuickLook
import SwiftUI

struct DocumentPage: Hashable {
    var item: Item
    var kind: SourceKind
}

struct DocumentDetail: PageReply, Equatable {
    struct Field: Decodable, Equatable { var name: String; var value: String }
    struct File: Decodable, Equatable {
        var name: String
        var type: String

        var icon: String {
            switch type {
            case "pdf": return "doc.richtext"
            case "doc", "docx", "rtf": return "doc.text"
            case "xls", "xlsx", "csv": return "tablecells"
            case "ppt", "pptx": return "play.rectangle"
            case "jpg", "jpeg", "png", "gif": return "photo"
            case "zip", "rar", "7z": return "archivebox"
            default: return "doc"
            }
        }
    }

    var ready: Bool
    var fields: [Field]?
    var files: [File]?
}

/// Đọc trang chi tiết bằng một WebView nằm dưới, rồi tải tạm tệp người dùng chọn.
@MainActor
final class DocumentModel: ObservableObject {
    enum FileState {
        case loading
        case ready(URL)
        case failed(String)
    }

    @Published private(set) var detail: DocumentDetail?
    @Published private(set) var error: String?
    @Published private(set) var needsLogin = false
    @Published private(set) var files: [Int: FileState] = [:]
    @Published var selected = 0

    let web: WebPage
    private var loading = false

    init(web: WebPage) { self.web = web }

    func load() async {
        guard detail == nil, !loading else { return }
        loading = true
        defer { loading = false }
        error = nil
        needsLogin = false
        var last: DocumentDetail?
        var away = 0.0
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            if web.isAway {
                away += 0.7
                if away > 10 {
                    needsLogin = true
                    error = "Phiên đăng nhập đã hết"
                    return
                }
                continue
            }
            away = 0
            guard let text = await web.evaluate("JSON.stringify(readDetail())"),
                  let now = try? JSONDecoder().decode(DocumentDetail.self, from: Data(text.utf8)), now.ready
            else { last = nil; continue }
            if now == last {
                detail = now
                // Mở sẵn tệp chính: ưu tiên PDF đầu tiên.
                selected = now.files?.firstIndex { $0.type == "pdf" } ?? 0
                #if DEBUG
                selected = Demo.openFile ?? selected
                #endif
                await openSelected()
                return
            }
            last = now
        }
        error = "Chưa đọc được trang chi tiết"
    }

    func retry() async {
        web.start()
        await load()
    }

    /// Tệp đang mở, để chia sẻ.
    var currentFile: URL? {
        if case .ready(let url)? = files[selected] { return url }
        return nil
    }

    /// Đặt tên tệp đúng như trên eGov để người nhận dễ nhận ra; giữ đuôi thật của tệp.
    static func named(_ url: URL, _ name: String) -> URL {
        let type = url.pathExtension
        var base = (name.replacingOccurrences(of: ":", with: "-") as NSString).lastPathComponent
        if !type.isEmpty, base.lowercased().hasSuffix("." + type.lowercased()) { base = String(base.dropLast(type.count + 1)) }
        // Tên tệp trên iOS tối đa 255 byte, chữ có dấu chiếm nhiều byte.
        while base.utf8.count > 200 { base.removeLast() }
        guard !base.isEmpty, !base.hasPrefix(".") else { return url }
        let target = url.deletingLastPathComponent().appendingPathComponent(type.isEmpty ? base : base + "." + type)
        guard target != url, (try? FileManager.default.moveItem(at: url, to: target)) != nil else { return url }
        return target
    }

    func openSelected(again: Bool = false) async {
        let index = selected
        guard let list = detail?.files, list.indices.contains(index) else { return }
        if let state = files[index] {
            if case .failed = state, again {} else { return }
        }
        files[index] = .loading
        do {
            let url = try await web.downloadFile(index, type: list[index].type)
            files[index] = .ready(Self.named(url, list[index].name))
        } catch {
            files[index] = .failed((error as? FileError)?.message ?? (error as NSError).webSummary)
        }
    }
}

/// Màn hình đọc văn bản bằng giao diện iOS. App chỉ đọc, không có nút xử lý nào.
struct DocumentScreen: View {
    private enum Pane { case content, info }

    @EnvironmentObject private var app: AppModel
    @StateObject private var web: WebPage
    @StateObject private var model: DocumentModel
    @State private var pane = Demo.showInfo ? Pane.info : Pane.content
    @State private var showWeb: Bool
    /// Đọc toàn màn hình: ẩn mọi thứ trừ nội dung tệp.
    @State private var full = Demo.showFull
    @State private var wholeTitle = false
    /// Tăng mỗi lần bấm Tìm trong tệp.
    @State private var find = 0
    private let page: DocumentPage
    private let onRead: () -> Void

    init(page: DocumentPage, onRead: @escaping () -> Void = {}) {
        self.page = page
        self.onRead = onRead
        var web: WebPage?
        #if DEBUG
        if let html = Demo.detailHTML {
            web = WebPage(url: page.kind.url, autoStart: false)
            web?.loadForTest(html)
        }
        #endif
        let made = web ?? WebPage(url: page.item.documentURL ?? page.kind.url)
        _web = StateObject(wrappedValue: made)
        _model = StateObject(wrappedValue: DocumentModel(web: made))
        // Chưa có liên kết tới trang chi tiết thì chỉ còn cách mở trang web.
        _showWeb = State(initialValue: page.item.documentURL == nil && Demo.detailHTML == nil)
    }

    var body: some View {
        ZStack {
            WebPageView(page: web)
                .ignoresSafeArea(edges: .bottom)
                .accessibilityHidden(!showWeb)
            if !showWeb {
                native.background(Color(.systemBackground).ignoresSafeArea())
            }
        }
        .navigationTitle(page.item.no.isEmpty ? "Văn bản" : page.item.no)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(full ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(full)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if showWeb { WebControls(page: web) }
                // Chỉ gửi khi người dùng tự bấm và tự chọn nơi nhận.
                if !showWeb, let file = model.currentFile {
                    ShareLink(item: file) { Label("Chia sẻ tệp", systemImage: "square.and.arrow.up") }
                }
                if showWeb, page.item.documentURL != nil {
                    Button { showWeb = false } label: { Label("Bản dễ đọc", systemImage: "doc.plaintext") }
                } else if !showWeb {
                    Menu {
                        if let file = model.currentFile, pane == .content {
                            Button { setFull(true) } label: { Label("Toàn màn hình", systemImage: "arrow.up.left.and.arrow.down.right") }
                            if file.pathExtension.lowercased() == "pdf" {
                                Button { find += 1 } label: { Label("Tìm trong tệp", systemImage: "doc.text.magnifyingglass") }
                            }
                        }
                        if page.item.documentURL != nil {
                            Button { showWeb = true } label: { Label("Mở trang eGov", systemImage: "safari") }
                        }
                    } label: { Label("Thêm", systemImage: moreIcon) }
                }
            }
        }
        // Tệp mở từ chính trang web thì vẫn dùng Quick Look toàn màn hình.
        .quickLookPreview($web.file)
        .onDisappear { WebPage.deleteFiles() }
        .task(id: showWeb) { if !showWeb { await model.load() } }
        .onChange(of: model.detail) { if $0 != nil { onRead() } }
        .onChange(of: model.selected) { _ in Task { await model.openSelected() } }
    }

    private var native: some View {
        VStack(spacing: 0) {
            if !full {
                if !page.item.title.isEmpty {
                    // Chạm để xem trọn trích yếu.
                    Text(page.item.title).font(.subheadline.weight(.medium)).lineLimit(wholeTitle ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation { wholeTitle.toggle() } }
                        .padding(.horizontal)
                        .padding(.top, 6)
                }
                Picker("Phần", selection: $pane) {
                    Text("Nội dung").tag(Pane.content)
                    Text("Thông tin").tag(Pane.info)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            if pane == .content { content } else { info }
        }
        .overlay(alignment: .topTrailing) {
            if full {
                Button { setFull(false) } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.body.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Circle()).glassFloat(in: Circle(), interactive: true)
                }
                .accessibilityLabel("Thoát toàn màn hình")
                .padding(12)
            }
        }
    }

    private func setFull(_ on: Bool) { withAnimation(.easeInOut(duration: 0.2)) { full = on } }

    // MARK: Nội dung tệp

    @ViewBuilder private var content: some View {
        let files = model.detail?.files ?? []
        if files.count > 1, !full {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassGroup {
                    HStack(spacing: 8) {
                        ForEach(files.indices, id: \.self) { i in
                            Button { withAnimation(.snappy) { model.selected = i } } label: {
                                Label(files[i].name, systemImage: files[i].icon)
                                    .font(.footnote).lineLimit(1).frame(maxWidth: 220)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .glassChip(on: i == model.selected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(i == model.selected ? .isSelected : [])
                        }
                    }
                    // Khung gom kính ép hẹp các nút, làm tên tệp bị rút ngắn.
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
                }
            }
            .showsGlassShadow()
        }
        if !full { Divider() }
        if let error = model.error {
            problem(error) {
                if model.needsLogin { Button("Đăng nhập eGov") { app.openLogin() } }
                Button("Thử lại") { Task { await model.retry() } }
            }
        } else if model.detail == nil {
            wait("Đang mở văn bản…")
        } else if files.isEmpty {
            problem("Văn bản này không có tệp đính kèm.") { Button("Xem thông tin") { pane = .info } }
        } else {
            switch model.files[model.selected] {
            case .ready(let url):
                FileView(url: url, find: find) { setFull(!full) }.id(url).ignoresSafeArea(edges: .bottom)
            case .failed(let message):
                problem(message) { Button("Thử lại") { Task { await model.openSelected(again: true) } } }
            default:
                wait("Đang tải tệp…")
            }
        }
    }

    private func wait(_ text: String) -> some View {
        VStack(spacing: 12) { ProgressView(); Text(text).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func problem<Actions: View>(_ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.questionmark").font(.largeTitle).foregroundStyle(.secondary)
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            actions()
            if page.item.documentURL != nil { Button("Mở trang eGov") { showWeb = true } }
        }
        .buttonStyle(.bordered)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Thông tin

    /// Trong lúc trang chưa đọc xong thì dùng thông tin đã có ở danh sách.
    private var fields: [DocumentDetail.Field] {
        if let fields = model.detail?.fields { return fields }
        let x = page.item
        return [("Trích yếu", x.title), ("Số ký hiệu", x.no), (SearchField.serial.label(page.kind), x.serial),
                ("CQ ban hành", x.from), ("Loại văn bản", x.kind), ("Người ký", x.signer),
                ("Ngày ban hành", x.issued), ("Ngày nhận", x.received)]
            .filter { !$0.1.isEmpty }.map { DocumentDetail.Field(name: $0.0, value: $0.1) }
    }

    private var info: some View {
        List {
            Section {
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(field.name).font(.caption).foregroundStyle(.secondary)
                        Text(field.value).textSelection(.enabled)
                    }
                    .padding(.vertical, 1)
                }
            }
            if let files = model.detail?.files, !files.isEmpty {
                Section("Tệp đính kèm") {
                    ForEach(files.indices, id: \.self) { i in
                        Button { model.selected = i; pane = .content } label: {
                            Label(files[i].name, systemImage: files[i].icon)
                        }
                    }
                }
            }
        }
    }
}

private struct WebControls: View {
    @ObservedObject var page: WebPage
    var body: some View {
        if page.canGoBack {
            Button { page.goBack() } label: { Label("Trang trước", systemImage: "arrow.uturn.backward") }
        }
        ReloadButton(page: page)
    }
}

// MARK: Trình đọc tệp

/// PDF dùng PDFKit; Word, Excel, PowerPoint, ảnh… dùng Quick Look có sẵn của iOS.
struct FileView: View {
    let url: URL
    var find = 0
    var onTap: () -> Void = {}

    var body: some View {
        if url.pathExtension.lowercased() == "pdf" {
            PDFFile(url: url, find: find, onTap: onTap)
        } else if QLPreviewController.canPreview(url as NSURL) {
            QuickLookFile(url: url)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "archivebox").font(.largeTitle)
                Text("iOS không mở được loại tệp .\(url.pathExtension) này.")
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct PDFFile: View {
    let url: URL
    let find: Int
    let onTap: () -> Void
    @State private var page = 1
    @State private var count = 0

    var body: some View {
        PDFPages(url: url, find: find, onTap: onTap, page: $page, count: $count)
            .overlay(alignment: .bottom) {
                if count > 1 {
                    Text("\(page) / \(count)").font(.footnote.monospacedDigit())
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassFloat(in: Capsule())
                        .padding(.bottom, 24)
                        .accessibilityLabel("Trang \(page) trên \(count)")
                }
            }
    }
}

private struct PDFPages: UIViewRepresentable {
    let url: URL
    let find: Int
    let onTap: () -> Void
    @Binding var page: Int
    @Binding var count: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = false
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        view.autoScales = true
        view.isFindInteractionEnabled = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        let twice = UITapGestureRecognizer(target: nil, action: nil)
        twice.numberOfTapsRequired = 2
        for gesture in [tap, twice] {
            gesture.delegate = context.coordinator
            gesture.cancelsTouchesInView = false
            view.addGestureRecognizer(gesture)
        }
        // Chạm hai lần là phóng to của PDFKit, không phải ẩn hiện các nút.
        tap.require(toFail: twice)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.moved(_:)),
                                               name: .PDFViewPageChanged, object: view)
        let total = view.document?.pageCount ?? 0
        DispatchQueue.main.async { count = total }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        let last = context.coordinator.parent.find
        context.coordinator.parent = self
        if find != last {
            DispatchQueue.main.async { view.findInteraction.presentFindNavigator(showingReplace: false) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        fileprivate var parent: PDFPages
        fileprivate init(_ parent: PDFPages) { self.parent = parent }

        @objc func tapped() { parent.onTap() }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func moved(_ note: Notification) {
            guard let view = note.object as? PDFView, let current = view.currentPage,
                  let index = view.document?.index(for: current) else { return }
            DispatchQueue.main.async { self.parent.page = index + 1 }
        }
    }
}

private struct QuickLookFile: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Source { Source(url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Source: NSObject, QLPreviewControllerDataSource {
        private let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
