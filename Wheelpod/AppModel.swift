import Foundation
import Observation

/// アプリ全体で使うもの。
@Observable
final class AppModel {
    let work: WorkQueue
    let updater: AppUpdater
    let library: Library
    let devices: DeviceMonitor

    init() {
        work = WorkQueue()
        updater = AppUpdater(work: work)
        library = Library(work: work)
        devices = DeviceMonitor(work: work)
    }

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
