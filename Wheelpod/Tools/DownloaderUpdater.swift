import Foundation
import Observation

/// yt-dlp の更新。
///
/// 動画サイトの変更に追い付くために、アプリ本体より早く更新が必要になることがある。
@Observable
final class DownloaderUpdater {
    private(set) var isBusy = false
    /// いまの版と、確認や更新の結果。
    private(set) var message = "バージョン \(Toolbox.current.ytdlpVersion)"

    /// 新しい版があれば、ダウンロードして入れ替える。
    func update() {
        guard !isBusy else { return }
        isBusy = true
        message = "確認しています…"
        Task {
            message = await updatedMessage()
            isBusy = false
        }
    }

    private func updatedMessage() async -> String {
        let current = Toolbox.current.ytdlpVersion
        do {
            let release = try await YTDLPRelease.latest()
            guard Toolbox.isVersion(current, olderThan: release.version) else {
                return "バージョン \(current)（最新です）"
            }
            message = "バージョン \(release.version) をダウンロードしています…"
            try await release.install(in: Toolbox.ytdlpUpdates)
            return "バージョン \(release.version)（更新しました）"
        } catch {
            return "更新できませんでした。\(explanation(of: error))"
        }
    }
}
