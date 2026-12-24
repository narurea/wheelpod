import Foundation
import Observation

/// アプリ全体で使うもの。
@Observable
final class AppModel {
    let work: WorkQueue
    let player: Player
    let library: Library
    let devices: DeviceMonitor
    let downloads: DownloadList
    let updater: AppUpdater
    let downloaderUpdater = DownloaderUpdater()
    let autoOpen = AutoOpen()

    init(
        libraryFolder: URL = Library.savedFolder, findDevices: @escaping @Sendable () -> [Device] = Device.connected
    ) {
        work = WorkQueue()
        player = Player()
        library = Library(folder: libraryFolder, work: work, player: player)
        devices = DeviceMonitor(work: work, player: player, find: findDevices)
        downloads = DownloadList(library: library)
        updater = AppUpdater(waitingFor: [work, downloads.queue])
    }

    /// 終わるのに時間のかかる作業。
    var queues: [WorkQueue] { [work, downloads.queue] }

    /// `browser` で選んだもののコピー先。
    func copyTargets(from browser: FileBrowser) -> [CopyTarget] {
        switch browser.place.kind {
        case .library:
            devices.devices
                .filter { $0.info.rockbox != nil }
                .map { CopyTarget(title: "「\($0.info.name)」にコピー", browser: $0.browser) }
        case .device:
            [CopyTarget(title: "Mac にコピー", browser: library.browser)]
        }
    }

    /// `browser` で選んだ曲を足せるプレイリスト。
    func playlistTargets(from browser: FileBrowser) -> [PlaylistTarget] {
        let targets = devices.devices.filter {
            $0.info.rockbox != nil && (browser.place.kind == .library || $0.browser === browser)
        }
        return targets.map { device in
            PlaylistTarget(
                title: targets.count > 1 ? "「\(device.info.name)」のプレイリストに追加" : "プレイリストに追加",
                playlists: device.playlists
            )
        }
    }

    /// サイドバーに落とされたものを受け取る。
    ///
    /// ライブラリと iPod の間では同じ階層に、ほかから持ってきたものは Music にコピーする。
    func receive(_ urls: [URL], in browser: FileBrowser) {
        for (place, urls) in grouped(urls) where place != browser.place {
            if let place {
                browser.mirror(urls, from: place)
            } else {
                browser.add(urls, into: browser.place.musicFolder)
            }
        }
    }

    /// プレイリストに落とされた曲を足す。
    func add(_ urls: [URL], to id: Playlist.ID, before entry: Playlist.Entry.ID?, in playlists: PlaylistLibrary) {
        for (place, urls) in grouped(urls) {
            playlists.add(urls, from: place, to: id, before: entry)
        }
    }

    /// もとの場所ごとに分ける。ライブラリでも iPod でもないところのものは `nil`。
    private func grouped(_ urls: [URL]) -> [Place?: [URL]] {
        let places = [library.browser.place] + devices.devices.map(\.browser.place)
        return Dictionary(grouping: urls) { url in places.first { $0.components(of: url) != nil } }
    }
}
