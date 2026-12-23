import BackgroundTasks
import UIKit

@MainActor
enum BackgroundRefresh {
    /// Trùng với BGTaskSchedulerPermittedIdentifiers trong project.yml.
    nonisolated static let id = "com.canhan.thongbaoegov.refresh"

    /// Phải gọi trước khi app khởi động xong.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            MainActor.assumeIsolated { handle(task) }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
            AppModel.shared.setScheduleError(nil)
        } catch {
            let off = (error as? BGTaskScheduler.Error)?.code == .unavailable
            AppModel.shared.setScheduleError(off
                ? "iOS không cho chạy nền. Hãy bật Cài đặt > Cài đặt chung > Làm mới ứng dụng trong nền."
                : "Không hẹn được lượt nền: \(error.localizedDescription)")
        }
    }

    private static func handle(_ task: BGTask) {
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
            let outcome = await model.checkInBackground(run)
            finish(outcome.ok, outcome.result)
        }
        task.expirationHandler = {
            DispatchQueue.main.async {
                work.cancel()
                finish(false, "iOS hết thời gian cho lượt này")
            }
        }
    }
}
