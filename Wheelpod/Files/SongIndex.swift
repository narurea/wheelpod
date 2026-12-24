import Foundation

/// 曲と動画を探すための一覧。ファイルの名前のほかに、曲名・アーティスト・アルバムからも探せる。
///
/// 曲の情報は1曲ずつ開かないと分からないので、名前だけですぐに探せるようにして、情報はあとから足していく。
final class SongIndex {
    private nonisolated struct Entry: Sendable {
        let item: FileItem
        /// 探せる形にそろえた、フォルダとファイルの名前。
        let path: String
        /// 探せる形にそろえた曲の情報。まだ読んでいなければ `nil`。
        var tags: String?
    }

    /// 一度に読む曲の数。
    private static let batchSize = 16

    private let place: Place
    private var entries: [Entry] = []
    /// これより前の曲は、情報を読み終わっている。
    private var readCount = 0

    init(place: Place) {
        self.place = place
    }

    /// `query` の言葉を全部含むもの。一覧でフォルダを全部開いたときと同じ順に並ぶ。
    func items(matching query: String) -> [FileItem] {
        let words = Self.words(in: query)
        return entries.filter { entry in
            // 数千曲を1文字入力するごとに調べるので、速い `strstr` を使う
            words.allSatisfy { strstr(entry.path, $0) != nil || strstr(entry.tags ?? "", $0) != nil }
        }.map(\.item)
    }

    /// ファイルを調べ直す。変わっていない曲の情報は、前に読んだものを使う。
    func reload() async {
        let new = await Self.entries(in: place, reusing: entries)
        guard !Task.isCancelled else { return }
        entries = new
        readCount = 0
    }

    /// 続きの曲の情報を読む。
    /// - Returns: 読むものが残っていなければ `false`。
    func readMoreTags() async -> Bool {
        let indices = Array(entries.indices[readCount...].lazy.filter { self.entries[$0].tags == nil }.prefix(Self.batchSize))
        guard let last = indices.last else { return false }
        let tags = await Self.tags(of: indices.map { entries[$0].item })
        // 待っている間に取り消されていたら、一覧が新しいものに替わっているかもしれない
        guard !Task.isCancelled else { return false }
        for (index, text) in zip(indices, tags) { entries[index].tags = text }
        readCount = last + 1
        return true
    }

    @concurrent
    private static func entries(in place: Place, reusing old: [Entry]) async -> [Entry] {
        let known = Dictionary(old.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
        func entries(in folder: URL, path: String) -> [Entry] {
            guard !Task.isCancelled, let items = try? FileItem.contents(of: folder) else { return [] }
            return items.flatMap { item in
                if item.isFolder {
                    // 「music」で全部が見つからないように、いちばん上のフォルダの名前は除く
                    return entries(in: item.url, path: folder == place.root ? "" : path + item.name + "\n")
                }
                guard Playlist.isSong(item.url) || VideoFile.isVideo(item.url) else { return [] }
                if let entry = known[item] { return [entry] }
                let stem = (item.name as NSString).deletingPathExtension
                return [Entry(item: item, path: folded(path + stem), tags: Playlist.isSong(item.url) ? nil : "")]
            }
        }
        return entries(in: place.root, path: "")
    }

    @concurrent
    private static func tags(of songs: [FileItem]) async -> [String] {
        await withTaskGroup(of: (Int, String).self) { group in
            for (index, song) in songs.enumerated() {
                group.addTask {
                    let tags = await SongInfo.tags(of: song.url) ?? SongTags()
                    return (index, folded([tags.title, tags.artist, tags.album, tags.albumArtist].joined(separator: "\n")))
                }
            }
            return await group.reduce(into: Array(repeating: "", count: songs.count)) { $0[$1.0] = $1.1 }
        }
    }

    // MARK: - 文字のそろえ方

    /// 空白で区切った言葉。
    nonisolated static func words(in query: String) -> [String] {
        folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// 大文字と小文字、全角と半角、ひらがなとカタカナ、アルファベットの記号（é など）の違いをなくす。
    nonisolated static func folded(_ text: String) -> String {
        let simple = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        let katakana = simple.applyingTransform(.hiraganaToKatakana, reverse: false) ?? simple
        // 濁点は残す。「か」で「が」が見つからないように、最後は1文字にまとめる
        let marks: ClosedRange<Unicode.Scalar> = "\u{300}"..."\u{36F}"
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: katakana.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !marks.contains($0) })
        return String(scalars).precomposedStringWithCanonicalMapping
    }
}
