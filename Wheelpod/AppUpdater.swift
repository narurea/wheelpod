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

    private let controller = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    @ObservationIgnored private var canCheckObservation: AnyCancellable?

    init() {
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
