import Combine
import Foundation
import Observation
import Sparkle

/// アプリ本体の更新。
///
/// 変更点の表示、ダウンロード、入れ替え、再起動は、Sparkle の標準の画面に任せる。
@Observable
final class AppUpdater {
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "不明"

    /// 確認を始められる状態か。Sparkle が裏でダウンロードしている間などは `false` になる。
    private(set) var canCheck = false

    private let relaunchGate: RelaunchGate
    private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var canCheckObservation: AnyCancellable?

    /// - Parameter queues: 終わるまで、入れ替えと再起動を待つ作業。
    init(waitingFor queues: [WorkQueue]) {
        relaunchGate = RelaunchGate(queues: queues)
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: relaunchGate,
            userDriverDelegate: nil
        )
        canCheckObservation = controller.updater
            .publisher(for: \.canCheckForUpdates)
            .sink { [weak self] in self?.canCheck = $0 }
    }

    /// 1日に1回、自動で確認するか。値は Sparkle が保存する。
    var checksAutomatically: Bool {
        get {
            access(keyPath: \.checksAutomatically)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.checksAutomatically) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    func check() {
        controller.updater.checkForUpdates()
    }
}

/// コピーやダウンロードが終わるまで、アプリの入れ替えと再起動を待たせる。
private final class RelaunchGate: NSObject, SPUUpdaterDelegate {
    private let queues: [WorkQueue]

    init(queues: [WorkQueue]) {
        self.queues = queues
    }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard queues.contains(where: \.isBusy) else { return false }
        whenAllIdle(installHandler)
        return true
    }

    private func whenAllIdle(_ action: @escaping () -> Void) {
        guard let busy = queues.first(where: \.isBusy) else {
            action()
            return
        }
        busy.whenIdle { [self] in whenAllIdle(action) }
    }
}
