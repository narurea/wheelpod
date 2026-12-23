import Foundation
import Observation

/// Mac に置く原本。
@Observable
final class Library {
    private static let folderKey = "libraryFolder"
    private static var standardFolder: URL { .musicDirectory.appending(component: "Wheelpod", directoryHint: .isDirectory) }

    private(set) var browser: FileBrowser
    private let work: WorkQueue

    init(work: WorkQueue) {
        self.work = work
        let saved = UserDefaults.standard.string(forKey: Self.folderKey)
        let folder = saved.map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Self.standardFolder
        browser = FileBrowser(place: Place(kind: .library, root: folder), work: work)
    }

    var folder: URL { browser.place.root }

    /// 保存先を変える。中身は移さない。
    func changeFolder(to folder: URL) {
        UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
        browser = FileBrowser(place: Place(kind: .library, root: folder), work: work)
    }
}
