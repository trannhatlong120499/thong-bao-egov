import BackgroundTasks
import UIKit

/// Hai loại lượt nền do iOS quyết định giờ chạy: lượt ngắn (khoảng 30 giây) và lượt dài (vài phút, thường lúc máy rảnh).
@MainActor
enum BackgroundRefresh {
    /// Trùng với BGTaskSchedulerPermittedIdentifiers trong project.yml.
    nonisolated static let shortID = "com.canhan.thongbaoegov.refresh"
    nonisolated static let longID = "com.canhan.thongbaoegov.processing"

    /// Phải gọi trước khi app khởi động xong.
    static func register() {
        for (id, seconds) in [(shortID, 25.0), (longID, 120.0)] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
                MainActor.assumeIsolated { handle(task, seconds: seconds) }
            }
        }
    }

    static func schedule() {
        let short = BGAppRefreshTaskRequest(identifier: shortID)
        short.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        let long = BGProcessingTaskRequest(identifier: longID)
        long.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        long.requiresNetworkConnectivity = true
        do {
            for request in [short, long] { try BGTaskScheduler.shared.submit(request) }
            AppModel.shared.setScheduleError(nil)
        } catch {
            let off = (error as? BGTaskScheduler.Error)?.code == .unavailable
            AppModel.shared.setScheduleError(off
                ? "iOS không cho chạy nền. Hãy bật Cài đặt > Cài đặt chung > Làm mới ứng dụng trong nền."
                : "Không hẹn được lượt nền: \(error.localizedDescription)")
        }
    }

    /// Những thứ khiến iOS không cho chạy nền, để hiện ở màn hình Trạng thái.
    static func blockers() -> [String] {
        var list: [String] = []
        switch UIApplication.shared.backgroundRefreshStatus {
        case .denied: list.append("Làm mới ứng dụng trong nền đang tắt cho eGov.")
        case .restricted: list.append("Máy này bị hạn chế làm mới ứng dụng trong nền.")
        default: break
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { list.append("Chế độ nguồn điện thấp đang bật, iOS sẽ không cho chạy nền.") }
        return list
    }

    static func pendingCount() async -> Int { await BGTaskScheduler.shared.pendingTaskRequests().count }

    private static func handle(_ task: BGTask, seconds: TimeInterval) {
        schedule() // hẹn lượt sau trước tiên, để lượt này hỏng cũng không đứt chuỗi
        let model = AppModel.shared
        let run = model.beginBackgroundRun()
        var finished = false
        func finish(_ ok: Bool, _ result: String) {
            guard !finished else { return }
            finished = true
            model.endBackgroundRun(run, result)
            task.setTaskCompleted(success: ok)
        }
        let work = Task { @MainActor in
            let outcome = await model.checkInBackground(run, seconds: seconds)
            finish(outcome.ok, outcome.result)
        }
        task.expirationHandler = {
            DispatchQueue.main.async {
                work.cancel()
                finish(false, [model.partialResult(run), "iOS hết thời gian cho lượt này"].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }
}
