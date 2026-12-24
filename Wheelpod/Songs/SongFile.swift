import Foundation
import System

/// 曲のファイルに入っている、曲名やジャケットの書き換え。
nonisolated enum SongFile {
    static func canEdit(_ file: URL) -> Bool {
        ["mp3", "m4a"].contains(file.pathExtension.lowercased())
    }

    /// `items` にある、書き換えられる曲。フォルダは、中の曲を全部含める。
    @concurrent
    static func editableSongs(in items: [FileItem]) async -> [FileItem] {
        await Playlist.songs(in: items.map(\.url)).filter(canEdit).compactMap(FileItem.init(url:))
    }

    /// 音はそのままで、`edit` のところだけを変える。
    ///
    /// Mac の別の場所で書き換え、正しく読めることを確かめてから、元の曲と入れ替える。
    /// - Returns: もう同じ内容で、書き換えなかったら `false`。
    /// - Throws: この曲だけの問題なら `FileProblem`。ほかのエラーは、続けてもほかの曲で同じことになる。
    @concurrent @discardableResult
    static func apply(_ edit: SongEdit, to song: FileItem, in place: Place) async throws -> Bool {
        // iPod が抜けたのではなく、この曲だけがなくなっている
        if FileItem(url: song.url) == nil, FileItem(url: place.root) != nil {
            throw FileProblem(name: song.name, error: Errno.noSuchFileOrDirectory)
        }
        let folder = URL.temporaryDirectory.appending(component: "Wheelpod-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appending(component: "original." + song.url.pathExtension)
        let edited = folder.appending(component: "edited." + song.url.pathExtension)
        // 途中で iPod が抜けても困らないように、先に全部を Mac に写す
        try FileManager.default.copyItem(at: song.url, to: original)

        let unreadable = FileProblem(name: song.name, reason: "このファイルの情報は、書き換えられません。")
        guard let old = await SongInfo.read(from: original) else { throw unreadable }
        var changes = edit.changes(from: old.tags)
        if changes.artwork == old.embeddedArtwork { changes.artwork = nil }
        guard !changes.isEmpty else { return false }
        do {
            try write(try contents(of: original, applying: changes), to: edited)
        } catch let problem as FileProblem {
            throw FileProblem(name: song.name, reason: problem.reason)
        } catch is ID3Tag.Unreadable, is MP4Tags.Unreadable {
            throw unreadable
        }
        guard let new = await SongInfo.read(from: edited), changes.areApplied(from: old, to: new) else {
            throw FileProblem(name: song.name, reason: "書き換えた曲を正しく読めなかったので、元の曲をそのまま残しました。")
        }

        var files = [(new: edited, old: song.url)]
        // フォルダのジャケットが、この曲のジャケットと同じものなら、一緒に変える
        let folderCover = song.url.deletingLastPathComponent().appending(component: "cover.jpg")
        if let artwork = changes.artwork, let oldArtwork = old.embeddedArtwork, (try? Data(contentsOf: folderCover)) == oldArtwork {
            let cover = folder.appending(component: "cover.jpg")
            try artwork.write(to: cover)
            files.append((cover, folderCover))
        }
        try Task.checkCancellation()
        try await replace(files, in: place)
        return true
    }

    private static func contents(of file: URL, applying changes: SongChanges) throws -> [Data] {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        if data.dropFirst(4).prefix(4) == Data("ftyp".utf8) {
            return try MP4Tags.applying(changes, to: data)
        }
        var tag = try ID3Tag(in: data)
        var sound = data.dropFirst(tag.length)
        guard let first = sound.first, first == 0xFF || tag.length > 0 else { throw ID3Tag.Unreadable() }
        // 終わりにある古い形式（ID3v1）の曲名は、変える前のまま残ってしまうので、取り除く
        if sound.suffix(128).starts(with: Data("TAG".utf8)) { sound = sound.dropLast(128) }
        tag.apply(changes)
        return [try tag.data, sound]
    }

    private static func write(_ pieces: [Data], to file: URL) throws {
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        for piece in pieces { try handle.write(contentsOf: piece) }
        try handle.close()
    }

    private static func replace(_ files: [(new: URL, old: URL)], in place: Place) async throws {
        let plan = CopyPlan(replacing: files, in: place)
        let (_, progress) = AsyncStream.makeStream(of: CopyProgress.self, bufferingPolicy: .bufferingNewest(1))
        let result = await plan.run(replacingConflicts: true, ffmpeg: Toolbox.current.ffmpeg, progress: progress)
        guard result.copiedCount < files.count else { return }
        var reason = result.problems.first?.reason ?? "書き込めませんでした。"
        if case .failed(let message) = result.interruption { reason = message }
        guard result.copiedCount == 0 else {
            throw FileProblem(name: FileItem.name(of: files[0].old), reason: "曲は変わりましたが、フォルダの cover.jpg は変えられませんでした。\(reason)")
        }
        switch result.interruption {
        case .cancelled: throw CancellationError()
        case .failed: throw Interruption(reason: reason)
        case nil: throw FileProblem(name: FileItem.name(of: files[0].old), reason: reason)
        }
    }

    /// 空き容量がない、iPod が抜けたなど、ほかの曲も書き込めない問題。
    private struct Interruption: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
}

nonisolated private extension SongChanges {
    /// 頼んだところだけが変わっているか。
    func areApplied(from old: SongInfo, to new: SongInfo) -> Bool {
        let keepsLength = abs((old.duration ?? 0) - (new.duration ?? 0)) < 0.5
        let hasTexts = Field.allCases.allSatisfy { field in
            guard let text = texts[field] else { return old.tags[field].isEmpty || new.tags[field] == old.tags[field] }
            return switch field {
            // M4A では数として入り、「03」は「3」になる
            case .track: Self.number(new.tags.track) == Self.number(text)
            case .year: new.tags.year == text.prefix(4)
            default: new.tags[field] == text
            }
        }
        return keepsLength && hasTexts && new.embeddedArtwork == artwork ?? old.embeddedArtwork
    }

    private static func number(_ text: String) -> Int? {
        Int(text.prefix { $0.isNumber })
    }
}
