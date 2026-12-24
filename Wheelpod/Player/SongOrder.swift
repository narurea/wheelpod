import Foundation

/// 続けて再生するときの、曲の順番。一覧でフォルダを全部開いたときの並びと同じ。
///
/// 曲が増えたり移動したりしても食い違わないように、先に全部を調べず、そのつど前後を探す。
nonisolated enum SongOrder {
    /// Mac で再生できる形式の拡張子。
    private static let extensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "flac", "caf"]

    static func isSong(_ item: FileItem) -> Bool {
        !item.isFolder && extensions.contains(item.url.pathExtension.lowercased())
    }

    /// `folder` の中で、最初の曲。
    @concurrent
    static func firstSong(in folder: URL) async -> FileItem? {
        search(contents(of: folder), forward: true)
    }

    /// `file` の次か前の曲。フォルダの端まで来たら、隣のフォルダに進む。`file` がなくなっていても探せる。
    @concurrent
    static func song(nextTo file: URL, in place: Place, forward: Bool) async -> FileItem? {
        var position = file
        var order = FileOrder(isFolder: false, name: FileItem.name(of: file))
        while place.components(of: position)?.isEmpty == false {
            position.deleteLastPathComponent()
            let rest = contents(of: position).filter { forward ? order < $0.order : $0.order < order }
            if let song = search(rest, forward: forward) { return song }
            order = FileOrder(isFolder: true, name: FileItem.name(of: position))
        }
        return nil
    }

    private static func search(_ items: [FileItem], forward: Bool) -> FileItem? {
        for item in forward ? items : items.reversed() {
            if isSong(item) { return item }
            if item.isFolder, let song = search(contents(of: item.url), forward: forward) { return song }
        }
        return nil
    }

    private static func contents(of folder: URL) -> [FileItem] {
        (try? FileItem.contents(of: folder)) ?? []
    }
}
