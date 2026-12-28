import AVFoundation
import UIKit

/// Công tắc "Luôn chạy ngầm": phát âm thanh câm để iOS không tạm dừng app, rồi cứ 15 phút tự kiểm tra một lần.
/// Trộn chung với âm thanh khác nên không ngắt nhạc hay cuộc gọi. Mặc định tắt.
@MainActor
final class KeepAlive: ObservableObject {
    static let shared = KeepAlive()
    nonisolated static let interval: TimeInterval = 15 * 60
    private static let key = "keepAlive"

    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: KeepAlive.key)
    @Published private(set) var problem: String?

    private var player: AVAudioPlayer?
    private var loop: Task<Void, Never>?
    private var lastRun: Date?

    private init() {
        let center = NotificationCenter.default
        // Cuộc gọi hay ứng dụng khác chiếm âm thanh xong thì phát lại.
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt != AVAudioSession.InterruptionType.began.rawValue
                let reset = note.name == AVAudioSession.mediaServicesWereResetNotification
                Task { @MainActor in if ended || reset { KeepAlive.shared.play(fresh: reset) } }
            }
        }
    }

    func set(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if on { start() } else { stop() }
    }

    /// Gọi khi app mở; công tắc đang tắt thì không làm gì.
    func start() {
        guard isOn else { return }
        play(fresh: false)
        guard loop == nil else { return }
        loop = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { return }
                await tick()
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        player?.stop()
        player = nil
        problem = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play(fresh: Bool) {
        guard isOn else { return }
        if fresh { player = nil }
        if player?.isPlaying == true { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            let player = try self.player ?? AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            self.player = player
            problem = player.play() ? nil : "iOS không cho giữ app chạy ngầm. Mở lại app để thử lại."
        } catch {
            problem = "Chưa giữ được app chạy ngầm: \(error.localizedDescription)"
        }
    }

    private func tick() async {
        play(fresh: false)
        let model = AppModel.shared
        // Đang mở app thì đã có lượt kiểm tra thường; hết phiên thì đợi đăng nhập lại.
        guard UIApplication.shared.applicationState == .background, !model.data.needsLogin,
              Self.isDue(last: [lastRun, model.lastCheck].compactMap { $0 }.max(), now: Date()) else { return }
        lastRun = Date()
        let run = model.beginBackgroundRun()
        let outcome = await model.checkInBackground(run, seconds: 120)
        model.endBackgroundRun(run, "Luôn chạy ngầm · " + outcome.result)
    }

    nonisolated static func isDue(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        let passed = now.timeIntervalSince(last)
        return passed >= interval || passed < 0
    }

    /// Tệp WAV 5 giây toàn số 0.
    nonisolated static var silence: Data {
        let rate: UInt32 = 8000, bytes: UInt32 = rate * 2 * 5
        var data = Data()
        func text(_ s: String) { data.append(contentsOf: s.utf8) }
        func number<T: FixedWidthInteger>(_ n: T) { withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); number(36 + bytes); text("WAVEfmt ")
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(rate); number(rate * 2); number(UInt16(2)); number(UInt16(16))
        text("data"); number(bytes)
        data.append(Data(count: Int(bytes)))
        return data
    }
}
