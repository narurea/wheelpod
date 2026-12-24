import Foundation

/// コピー元と、コピー先のフォルダの組。
nonisolated struct CopySource: Hashable, Sendable {
    let url: URL
    let folder: URL

    /// `place` と同じ階層になるように、`destination` へコピーする組を作る。
    static func mirroring(_ urls: [URL], from place: Place, to destination: Place) -> [CopySource] {
        urls.compactMap { url in
            guard let components = place.components(of: url) else { return nil }
            let folder = components.dropLast().reduce(destination.root) { folder, name in
                folder.appending(component: PortableName.make(from: name))
            }
            return CopySource(url: url, folder: folder)
        }
    }
}

/// 何をどこへコピーするかを、書き込む前に調べた結果。
nonisolated struct CopyPlan: Sendable {
    struct File: Sendable {
        let item: FileItem
        let destination: URL
        /// 置き換えるファイルの大きさ。新しくコピーするときは `nil`。
        var replacedSize: Int64?
        /// iPod 用に変換してからコピーする動画なら、その変換。
        var conversion: VideoConversion?

        /// コピー先での大きさ。変換するものは、見込みの大きさ。
        var size: Int64 { conversion?.estimatedSize ?? item.size }
    }

    /// FAT32 に置けるファイルの大きさ。
    private static let maxFAT32FileSize: Int64 = 4_294_967_295

    let destination: Place
    /// 新しく作るフォルダ。
    private(set) var folders: [URL] = []
    /// コピー先にまだないファイル。
    private(set) var newFiles: [File] = []
    /// コピー先に、同じ名前で中身の違うファイルがあるもの。
    private(set) var conflicts: [File] = []
    /// コピー先に、同じファイルがすでにある数。
    private(set) var unchangedCount = 0
    private(set) var problems: [FileProblem] = []
    /// コピーが済むとコピー先にあるはずのファイル。頼まれた順に並ぶ。
    private(set) var targets: [URL] = []

    /// コピーした歌詞の代わりに、もう使わなくなる歌詞。
    private(set) var outdatedLyrics: [(old: URL, new: URL)] = []

    private var usedPaths: Set<String> = []

    /// 途中でタスクが取り消されたら、エラーを投げる。
    init(copying sources: [CopySource], to destination: Place) throws {
        self.destination = destination
        var paths = Set(sources.map(\.url.path))
        for source in sources {
            if let item = FileItem(url: source.url) {
                try add(item, to: source.folder)
                guard !item.isFolder else { continue }
                // 曲を選んだら、歌詞も一緒にコピーする
                for lyrics in LyricsFile.files(of: item.url) where paths.insert(lyrics.path).inserted {
                    if let lyrics = FileItem(url: lyrics) { try add(lyrics, to: source.folder) }
                }
            } else {
                problems.append(FileProblem(name: source.url.lastPathComponent, reason: "見つかりません。"))
            }
        }
    }

    /// 名前はそのままで、中身だけを入れ替える。
    init(replacing files: [(new: URL, old: URL)], in place: Place) {
        destination = place
        for (new, old) in files {
            if let item = FileItem(url: new), let existing = FileItem(url: old) {
                conflicts.append(File(item: item, destination: old, replacedSize: existing.size))
            } else {
                problems.append(FileProblem(name: old.lastPathComponent, reason: "見つかりません。"))
            }
        }
    }

    /// 変換する動画の長さを調べて、変換したあとの大きさを見積もる。
    @concurrent
    func measuringVideos(with ffmpeg: URL) async throws -> CopyPlan {
        var plan = self
        for list in [\CopyPlan.newFiles, \.conflicts] {
            for (index, file) in self[keyPath: list].enumerated() where file.conversion != nil {
                try Task.checkCancellation()
                plan[keyPath: list][index].conversion = try await .measuring(file.item.url, with: ffmpeg)
            }
        }
        return plan
    }

    /// Mac に元の動画を残して、iPod には変換したものを入れる。
    private func needsConversion(_ item: FileItem) -> Bool {
        destination.kind == .device && !item.isFolder && VideoFile.needsConversion(item.url)
    }

    private mutating func add(_ item: FileItem, to folder: URL) throws {
        try Task.checkCancellation()
        var target = folder.appending(component: PortableName.make(from: item.name))
        if needsConversion(item) {
            target = target.deletingPathExtension().appendingPathExtension(VideoConversion.fileExtension)
        }
        guard destination.canOpen(target) else {
            problems.append(FileProblem(name: item.name, reason: Place.tooLongMessage))
            return
        }
        if item.isFolder {
            try addFolder(item, at: target)
        } else {
            addFile(item, at: target)
        }
    }

    private mutating func addFolder(_ item: FileItem, at target: URL) throws {
        guard !target.path.hasPrefix(item.url.path + "/") else {
            problems.append(FileProblem(name: item.name, reason: "コピー先が、このフォルダの中にあります。"))
            return
        }
        if let existing = FileItem(url: target) {
            guard existing.isFolder else {
                problems.append(FileProblem(name: item.name, reason: "コピー先に、同じ名前のファイルがあります。"))
                return
            }
        } else {
            folders.append(target)
        }

        let children: [FileItem]
        do {
            children = try FileItem.contents(of: item.url)
        } catch {
            problems.append(FileProblem(name: item.name, error: error))
            return
        }
        for child in children {
            try add(child, to: target)
        }
    }

    private mutating func addFile(_ item: FileItem, at target: URL) {
        // 使えない記号を直した結果、2つのファイルが同じ名前になることがある
        guard usedPaths.insert(target.path.lowercased()).inserted else {
            problems.append(FileProblem(name: item.name, reason: "同じ名前になるファイルが、ほかにもあります。"))
            return
        }
        let conversion = needsConversion(item) ? VideoConversion() : nil
        guard destination.kind == .library || conversion != nil || item.size <= Self.maxFAT32FileSize else {
            problems.append(FileProblem(name: item.name, reason: "4 GB 以上のファイルは、iPod に入れられません。"))
            return
        }

        if let original = original(of: item, at: target) {
            targets.append(original)
            unchangedCount += 1
            return
        }
        targets.append(target)
        guard let existing = FileItem(url: target) else {
            newFiles.append(File(item: item, destination: target, conversion: conversion))
            // 時刻のある歌詞とない歌詞では、ファイルの形式が違う。両方あると、Rockbox は古い方を読むことがある
            if let other = LyricsFile.alternative(to: item.url), FileItem(url: other) == nil {
                let old = LyricsFile.sibling(of: target, withExtension: other.pathExtension)
                if FileItem(url: old) != nil { outdatedLyrics.append((old, target)) }
            }
            return
        }
        if existing.isFolder {
            problems.append(FileProblem(name: item.name, reason: "コピー先に、同じ名前のフォルダがあります。"))
        } else if conversion != nil || existing.size == item.size, Self.hasSameTime(existing, item) {
            unchangedCount += 1
        } else {
            conflicts.append(File(item: item, destination: target, replacedSize: existing.size, conversion: conversion))
        }
    }

    /// iPod 用に変換した動画をライブラリに戻そうとしているときの、もうある元の動画。
    private func original(of item: FileItem, at target: URL) -> URL? {
        guard destination.kind == .library, item.url.pathExtension.lowercased() == VideoConversion.fileExtension else { return nil }
        return VideoFile.convertibleExtensions.lazy
            .map { target.deletingPathExtension().appendingPathExtension($0) }
            .first { url in FileItem(url: url).map { Self.hasSameTime($0, item) } ?? false }
    }

    /// FAT32 の時刻は2秒単位なので、そのぶんのずれは同じとみなす。
    private static func hasSameTime(_ first: FileItem, _ second: FileItem) -> Bool {
        abs(first.modified.timeIntervalSince(second.modified)) <= 2
    }
}
