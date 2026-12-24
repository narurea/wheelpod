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

    /// サイドバーに落とされたものを受け取る。
    ///
    /// ライブラリと iPod の間では同じ階層に、ほかから持ってきたものは Music にコピーする。
    func receive(_ urls: [URL], in browser: FileBrowser) {
        var remaining = urls
        for place in [library.browser.place] + devices.devices.map(\.browser.place) where place != browser.place {
            browser.mirror(remaining.filter { place.components(of: $0) != nil }, from: place)
            remaining.removeAll { place.components(of: $0) != nil }
        }
        remaining.removeAll { browser.place.components(of: $0) != nil }
        browser.add(remaining, into: browser.place.musicFolder)
    }
}
