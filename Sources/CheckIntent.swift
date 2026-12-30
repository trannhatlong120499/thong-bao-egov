import AppIntents
import UIKit

/// Lệnh "Kiểm tra eGov" cho ứng dụng Phím tắt: người dùng tự đặt giờ chạy trong mục Tự động hoá.
/// Đỡ tốn pin hơn "Luôn chạy ngầm" vì app chỉ thức lúc được gọi.
struct CheckIntent: AppIntent {
    static var title: LocalizedStringResource = "Kiểm tra eGov"
    static var description = IntentDescription("Đọc văn bản đến, văn bản đi, lịch họp ở nền và thông báo nếu có mục mới.")
    static var openAppWhenRun = false

    /// iOS chỉ cho khoảng 30 giây mỗi lần gọi; chừa vài giây để lưu và gửi thông báo.
    static let seconds: TimeInterval = 25

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // Trả kết quả thay vì hộp thoại, để tự động hoá chạy im lặng.
        .result(value: await Self.check())
    }

    @MainActor
    private static func check() async -> String {
        let model = AppModel.shared
        let run = model.beginBackgroundRun()
        let hold = UIApplication.shared.beginBackgroundTask()
        let outcome = await model.checkInBackground(run, seconds: seconds)
        model.endBackgroundRun(run, "Phím tắt · " + outcome.result)
        UIApplication.shared.endBackgroundTask(hold)
        return outcome.result
    }
}

/// Để lệnh hiện sẵn trong ứng dụng Phím tắt, không cần cài đặt gì thêm.
struct EGovShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckIntent(), phrases: ["Kiểm tra \(.applicationName)"],
                    shortTitle: "Kiểm tra eGov", systemImageName: "tray.and.arrow.down")
    }
}
