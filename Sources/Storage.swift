import Foundation

/// Một tệp JSON trong sandbox, có FileProtection và không vào bản sao lưu.
struct Storage {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("eGov", isDirectory: true)
    var file = Storage.folder.appendingPathComponent("data.json")

    /// Ném lỗi khi tệp có thật nhưng chưa đọc được (máy vừa khởi động, chưa mở khoá),
    /// để nơi gọi không ghi đè dữ liệu cũ bằng dữ liệu trống.
    func load() throws -> SavedData {
        guard FileManager.default.fileExists(atPath: file.path) else { return SavedData() }
        let raw = try Data(contentsOf: file)
        return (try? JSONDecoder().decode(SavedData.self, from: raw)) ?? SavedData()
    }

    func save(_ data: SavedData) throws { try Storage.write(data, to: file) }

    static func write<T: Encodable>(_ value: T, to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        excludeFromBackup(folder)
        try JSONEncoder().encode(value)
            .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func delete() {
        try? FileManager.default.removeItem(at: file)
    }

    static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Thư mục WebKit giữ phiên đăng nhập; app chỉ gắn cờ không sao lưu, không đọc bên trong.
    static func excludeWebKitFromBackup() {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        for name in ["WebKit", "Cookies", "HTTPStorages"] {
            let url = library.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { excludeFromBackup(url) }
        }
    }
}
