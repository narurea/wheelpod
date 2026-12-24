import Foundation
import Observation

/// Mac に置く原本。
@Observable
final class Library {
    private static let folderKey = "libraryFolder"
    private static var standardFolder: URL { .musicDirectory.appending(component: "Wheelpod", directoryHint: .isDirectory) }

    /// 設定で選んだ保存先。
    static var savedFolder: URL {
        let saved = UserDefaults.standard.string(forKey: folderKey)
        return saved.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? standardFolder
    }

    private(set) var browser: FileBrowser
    private let work: WorkQueue
    private let player: Player

    init(folder: URL, work: WorkQueue, player: Player) {
        self.work = work
        self.player = player
        browser = FileBrowser(place: Place(kind: .library, root: folder), work: work, player: player)
    }

    var folder: URL { browser.place.root }

    /// 保存先を変える。中身は移さない。
    func changeFolder(to folder: URL) {
        UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
        browser = FileBrowser(place: Place(kind: .library, root: folder), work: work, player: player)
    }
}
