import Foundation

/// コピー以外の、ファイルの操作。
nonisolated enum FileOperations {
    /// ほかと重ならない名前で、新しいフォルダを作る。
    @concurrent
    static func createFolder(in folder: URL, of place: Place) async throws -> URL {
        var url = folder.appending(component: "新規フォルダ")
        var number = 2
        while FileItem(url: url) != nil {
            url = folder.appending(component: "新規フォルダ \(number)")
            number += 1
        }
        guard place.canOpen(url) else {
            throw FileProblem(name: url.lastPathComponent, reason: Place.tooLongMessage)
        }
        try place.makeFolder(at: url)
        return url
    }

    @concurrent
    static func rename(_ item: FileItem, to newName: String, in place: Place) async throws -> FileItem {
        var name = PortableName.make(from: newName)
        // 拡張子がなくなると、Rockbox で再生できない
        let pathExtension = item.url.pathExtension
        if !item.isFolder, !pathExtension.isEmpty, (name as NSString).pathExtension.isEmpty {
            name += ".\(pathExtension)"
        }
        let target = item.url.deletingLastPathComponent().appending(component: name)
        try move(item, to: target, in: place)
        guard let renamed = FileItem(url: target) else {
            throw FileProblem(name: name, reason: "見つかりません。")
        }
        return renamed
    }

    @concurrent
    static func move(
        _ urls: [URL], into folder: URL, of place: Place
    ) async -> (moved: [(from: URL, to: URL)], problems: [FileProblem]) {
        var moved: [(from: URL, to: URL)] = []
        var problems: [FileProblem] = []
        var movedLyrics: Set<String> = []
        for url in urls where !movedLyrics.contains(url.path) {
            do {
                guard let item = FileItem(url: url) else {
                    throw FileProblem(name: url.lastPathComponent, reason: "見つかりません。")
                }
                let target = folder.appending(component: item.url.lastPathComponent)
                movedLyrics.formUnion(try move(item, to: target, in: place).map(\.path))
                moved.append((item.url, target))
            } catch {
                problems.append(FileProblem(name: url.lastPathComponent, error: error))
            }
        }
        return (moved, problems)
    }

    /// Mac ではゴミ箱に移し、iPod では完全に消す。曲の歌詞も一緒に消す。
    @concurrent
    static func delete(_ items: [FileItem], from place: Place) async -> [FileProblem] {
        var problems: [FileProblem] = []
        let paths = Set(items.map(\.url.path))
        for item in items {
            guard !Task.isCancelled else { break }
            do {
                try place.remove(item.url)
                guard !item.isFolder else { continue }
                for lyrics in LyricsFile.companions(of: item.url) where !paths.contains(lyrics.path) { try place.remove(lyrics) }
            } catch {
                problems.append(FileProblem(name: item.name, error: error))
            }
        }
        place.flush()
        return problems
    }

    /// 曲なら、歌詞も一緒に移す。
    /// - Returns: 一緒に移した歌詞の、元の場所。
    @discardableResult
    private static func move(_ item: FileItem, to target: URL, in place: Place) throws -> [URL] {
        // 大文字と小文字だけを変えるときは、変えた先に自分自身が見つかる
        guard FileItem(url: target) == nil || isSameFile(item.url, target) else {
            throw FileProblem(name: item.name, reason: "同じ名前のものがあります。")
        }
        guard try canOpen(item, at: target, in: place) else {
            throw FileProblem(name: item.name, reason: Place.tooLongMessage)
        }
        let lyrics = item.isFolder ? [] : LyricsFile.companions(of: item.url)
        func newLocation(of lyrics: URL) -> URL { LyricsFile.sibling(of: target, withExtension: lyrics.pathExtension) }
        for old in lyrics {
            let new = newLocation(of: old)
            guard FileItem(url: new) == nil || isSameFile(old, new) else {
                throw FileProblem(name: item.name, reason: "移す先に、同じ名前の歌詞「\(FileItem.name(of: new))」があります。")
            }
        }
        try place.rename(item.url, to: target)
        for old in lyrics { try place.rename(old, to: newLocation(of: old)) }
        return lyrics
    }

    /// `target` に移したあとも、中のファイルまで Rockbox で開けるか。
    private static func canOpen(_ item: FileItem, at target: URL, in place: Place) throws -> Bool {
        guard place.kind == .device else { return true }
        guard place.canOpen(target) else { return false }
        guard item.isFolder else { return true }
        return try FileItem.contents(of: item.url).allSatisfy { child in
            try canOpen(child, at: target.appending(component: child.name), in: place)
        }
    }

    private static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        var firstInfo = stat()
        var secondInfo = stat()
        return lstat(first.path, &firstInfo) == 0 && lstat(second.path, &secondInfo) == 0
            && firstInfo.st_dev == secondInfo.st_dev && firstInfo.st_ino == secondInfo.st_ino
    }
}
