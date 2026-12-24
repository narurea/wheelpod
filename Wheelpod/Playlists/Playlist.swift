import Foundation
import System

/// iPod のプレイリスト1つ。曲の場所を、流す順に1行ずつ書いたファイル（`.m3u8`）。
nonisolated struct Playlist: Identifiable, Sendable {
    struct Entry: Identifiable, Sendable {
        fileprivate(set) var id = UUID()
        /// 曲のファイル。
        fileprivate(set) var file: URL
        /// 曲のファイルが見つからないか。
        fileprivate(set) var isMissing = false
        /// この曲の前の行にある、「#」で始まる注釈。
        fileprivate var comments: [String] = []

        init(file: URL) {
            self.file = file
        }
    }

    /// Rockbox 4.0 で曲として再生できる形式の拡張子。`mp4` も再生できるが、動画のことが多いので除く。
    private static let extensions: Set<String> = [
        "mp3", "mp2", "mp1", "mpa", "m4a", "m4b", "aac", "wav", "aif", "aiff", "flac", "ogg", "oga", "opus", "spx",
        "wma", "mpc", "wv", "ape", "tta", "ac3", "a52", "au", "shn",
    ]
    private static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    private(set) var id = UUID()
    fileprivate(set) var url: URL
    var entries: [Entry] = []
    /// 最後の曲より後ろにある注釈。
    private var lastComments: [String] = []

    var name: String { (FileItem.name(of: url) as NSString).deletingPathExtension }

    // MARK: - 読み込み

    /// iPod にある、すべてのプレイリスト。
    @concurrent
    static func all(in place: Place) async throws -> [Playlist] {
        guard FileItem(url: place.playlistFolder) != nil else { return [] }
        return try FileItem.contents(of: place.playlistFolder)
            .filter { !$0.isFolder && ["m3u8", "m3u"].contains($0.url.pathExtension.lowercased()) }
            .compactMap { try? Playlist(url: $0.url, contents: Data(contentsOf: $0.url), in: place) }
    }

    private init(url: URL) {
        self.url = url
    }

    private init(url: URL, contents: Data, in place: Place) {
        self.url = url
        let candidates: [String]
        if contents.starts(with: Self.byteOrderMark) {
            candidates = [String(decoding: contents.dropFirst(Self.byteOrderMark.count), as: UTF8.self)]
        } else if let text = String(data: contents, encoding: .utf8) {
            candidates = [text]
        } else {
            // 古い `.m3u` には、文字の表し方が書いていない
            candidates = [String.Encoding.shiftJIS, .isoLatin1].compactMap { String(data: contents, encoding: $0) }
        }
        // いちばん多くの曲が見つかる読み方が、正しい読み方
        for text in candidates {
            var other = Playlist(url: url)
            other.read(text, in: place)
            if entries.isEmpty || other.foundCount > foundCount {
                (entries, lastComments) = (other.entries, other.lastComments)
            }
        }
    }

    private var foundCount: Int { entries.count { !$0.isMissing } }

    private mutating func read(_ text: String, in place: Place) {
        for var line in text.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
            while line.hasSuffix(" ") || line.hasSuffix("\t") { line.removeLast() }
            if line.hasPrefix("#") {
                lastComments.append(line)
            } else if !line.isEmpty {
                var entry = Entry(file: Self.file(at: line, in: place))
                entry.isMissing = FileItem(url: entry.file) == nil
                entry.comments = lastComments
                lastComments = []
                entries.append(entry)
            }
        }
    }

    /// Rockbox と同じように、行に書いてある場所を読み取る。
    private static func file(at line: String, in place: Place) -> URL {
        var path = line.replacing("\\", with: "/")
        // Windows の「C:」
        if let drive = path.prefixMatch(of: /[A-Za-z]:(?=\/)/) { path.removeSubrange(drive.range) }
        var components = path.hasPrefix("/") ? [] : place.components(of: place.playlistFolder) ?? []
        for component in path.split(separator: "/") {
            switch component {
            case ".": break
            case "..": _ = components.popLast()
            default: components.append(String(component))
            }
        }
        return components.reduce(place.root) { $0.appending(component: $1) }
    }

    /// 前に読み込んだものと同じところは、選んだままになるように、同じ ID にする。
    mutating func keepIDs(of old: Playlist) {
        id = old.id
        guard entries.map(\.file) == old.entries.map(\.file) else { return }
        for index in entries.indices { entries[index].id = old.entries[index].id }
    }

    // MARK: - 書き込み

    @concurrent
    static func create(named name: String, in place: Place) async throws -> Playlist {
        let playlist = Playlist(url: place.playlistFolder.appending(component: fileName(for: name, extension: "m3u8")))
        guard place.canOpen(playlist.url) else { throw FileProblem(name: name, reason: Place.tooLongMessage) }
        guard FileItem(url: playlist.url) == nil else { throw Errno.fileExists }
        try await playlist.save(in: place)
        return playlist
    }

    /// 名前を変えて、新しい場所を返す。
    @concurrent
    func renamed(to name: String, in place: Place) async throws -> URL {
        guard let item = FileItem(url: url) else { throw Errno.noSuchFileOrDirectory }
        return try await FileOperations.rename(item, to: Self.fileName(for: name, extension: url.pathExtension), in: place).url
    }

    private static func fileName(for name: String, extension pathExtension: String) -> String {
        // 「.」で始まる名前は、Rockbox の画面に出ない
        PortableName.make(from: String(name.drop { $0 == "." || $0 == " " })) + ".\(pathExtension)"
    }

    mutating func changeFile(to url: URL) {
        self.url = url
    }

    /// 途中で iPod が抜けても前の内容が残るように、別のファイルに最後まで書いてから、入れ替える。
    @concurrent
    func save(in place: Place) async throws {
        let lines = entries.flatMap { $0.comments + [Self.path(of: $0.file, in: place)] } + lastComments
        // `.m3u` も UTF-8 として読まれるように、いつも先頭に印を付ける。
        // Rockbox は改行を足さずに続きを書くので、最後の行も改行で終える
        let contents = Self.byteOrderMark + Data(lines.map { $0 + "\n" }.joined().utf8)

        if FileItem(url: place.playlistFolder) == nil { try place.makeFolder(at: place.playlistFolder) }
        let staged = place.root.appending(component: ".wheelpod-playlist")
        let output = try FileDescriptor.open(
            FilePath(staged.path), .writeOnly, options: [.create, .truncate], permissions: [.ownerReadWrite, .groupRead, .otherRead]
        )
        do {
            try output.closeAfter {
                _ = try output.writeAll(contents)
                guard fsync(output.rawValue) == 0 else { throw Errno(rawValue: errno) }
            }
            try place.rename(staged, to: url)
        } catch {
            unlink(staged.path)
            throw error
        }
        place.flush()
    }

    /// プレイリストのフォルダから見た、曲の場所。
    private static func path(of file: URL, in place: Place) -> String {
        let path = (place.components(of: file) ?? []).joined(separator: "/").precomposedStringWithCanonicalMapping
        // Rockbox は、フォルダとつないだ長さが上限を超えると開けない。そのときは、いちばん上からの場所を書く
        let joined = "/\(place.playlistFolder.lastPathComponent)/../\(path)"
        return (joined.utf8.count <= Place.maxRockboxPathLength ? "../" : "/") + path
    }

    /// 移した曲の場所を書き換える。変わったところがあれば `true`。
    mutating func update(moved: [(from: URL, to: URL)]) -> Bool {
        var isChanged = false
        for index in entries.indices {
            for (from, to) in moved {
                let old = from.pathComponents
                let current = entries[index].file.pathComponents
                // FAT32 では、大文字と小文字を区別しない
                guard current.count >= old.count, zip(old, current).allSatisfy({ $0.caseInsensitiveCompare($1) == .orderedSame })
                else { continue }
                entries[index].file = current.dropFirst(old.count).reduce(to) { $0.appending(component: $1) }
                entries[index].isMissing = false
                isChanged = true
                break
            }
        }
        return isChanged
    }

    // MARK: - 曲を探す

    /// `urls` にある曲。フォルダは、中の曲を、一覧で見える順に並べる。
    @concurrent
    static func songs(in urls: [URL]) async -> [URL] {
        songs(in: urls.compactMap(FileItem.init(url:)))
    }

    private static func songs(in items: [FileItem]) -> [URL] {
        items.flatMap { item in
            if item.isFolder { return songs(in: (try? FileItem.contents(of: item.url)) ?? []) }
            return extensions.contains(item.url.pathExtension.lowercased()) ? [item.url] : []
        }
    }
}
