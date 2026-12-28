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
    private let page: DocumentPage

    init(page: DocumentPage) {
        self.page = page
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
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if showWeb { WebControls(page: web) }
                // Chỉ gửi khi người dùng tự bấm và tự chọn nơi nhận.
                if !showWeb, let file = model.currentFile {
                    ShareLink(item: file) { Label("Chia sẻ tệp", systemImage: "square.and.arrow.up") }
                }
                if page.item.documentURL != nil {
                    Button { showWeb.toggle() } label: {
                        Label(showWeb ? "Bản dễ đọc" : "Trang eGov", systemImage: showWeb ? "doc.plaintext" : "safari")
                    }
                }
            }
        }
        // Tệp mở từ chính trang web thì vẫn dùng Quick Look toàn màn hình.
        .quickLookPreview($web.file)
        .onDisappear { WebPage.deleteFiles() }
        .task(id: showWeb) { if !showWeb { await model.load() } }
        .onChange(of: model.selected) { _ in Task { await model.openSelected() } }
    }

    private var native: some View {
        VStack(spacing: 0) {
            Picker("Phần", selection: $pane) {
                Text("Nội dung").tag(Pane.content)
                Text("Thông tin").tag(Pane.info)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            if pane == .content { content } else { info }
        }
    }

    // MARK: Nội dung tệp

    @ViewBuilder private var content: some View {
        let files = model.detail?.files ?? []
        if files.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(files.indices, id: \.self) { i in
                        Button { model.selected = i } label: {
                            Label(files[i].name, systemImage: files[i].icon)
                                .font(.footnote).lineLimit(1).frame(maxWidth: 220)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .foregroundStyle(i == model.selected ? Color.white : Color.primary)
                                .background(i == model.selected ? Color.accentColor : Color(.secondarySystemBackground), in: Capsule())
                        }
                        .accessibilityAddTraits(i == model.selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        Divider()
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
                FileView(url: url).id(url).ignoresSafeArea(edges: .bottom)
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

    var body: some View {
        if url.pathExtension.lowercased() == "pdf" {
            PDFFile(url: url)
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
    @State private var page = 1
    @State private var count = 0

    var body: some View {
        PDFPages(url: url, page: $page, count: $count)
            .overlay(alignment: .bottom) {
                if count > 1 {
                    Text("\(page) / \(count)").font(.footnote.monospacedDigit())
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 24)
                        .accessibilityLabel("Trang \(page) trên \(count)")
                }
            }
    }
}

private struct PDFPages: UIViewRepresentable {
    let url: URL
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
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.moved(_:)),
                                               name: .PDFViewPageChanged, object: view)
        let total = view.document?.pageCount ?? 0
        DispatchQueue.main.async { count = total }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}

    final class Coordinator: NSObject {
        private let parent: PDFPages
        init(_ parent: PDFPages) { self.parent = parent }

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
