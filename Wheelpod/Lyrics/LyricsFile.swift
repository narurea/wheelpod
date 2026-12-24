import Foundation
import System

/// 曲と同じ場所に、同じ名前で置く歌詞のファイル。Rockbox の lrcplayer が、この場所から探す。
nonisolated enum LyricsFile {
    /// Rockbox が探す順番。`.lrc` の中では、時刻のない行は無視される。
    private static let extensions = ["lrc", "txt"]
    private static let maxSize = 1_000_000

    private static func fileExtension(for lyrics: Lyrics) -> String { lyrics.isSynced ? "lrc" : "txt" }

    /// `song` の歌詞のファイル。いまあるものだけを返す。
    static func files(of song: URL) -> [URL] {
        guard Playlist.isSong(song) else { return [] }
        return extensions.map { sibling(of: song, withExtension: $0) }.filter { FileItem(url: $0)?.isFolder == false }
    }

    /// `song` を移したり消したりするときに、一緒に扱う歌詞のファイル。
    ///
    /// 形式だけが違う同じ名前の曲が残るなら、その曲のために置いておく。
    static func companions(of song: URL) -> [URL] {
        let files = files(of: song)
        let own = song.pathExtension.lowercased()
        let isShared = !files.isEmpty && Playlist.extensions.contains {
            $0 != own && FileItem(url: sibling(of: song, withExtension: $0)) != nil
        }
        return isShared ? [] : files
    }

    static func sibling(of file: URL, withExtension fileExtension: String) -> URL {
        file.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    /// `lyrics` と同じ曲の、もう1つの形式の歌詞の場所。歌詞のファイルでなければ `nil`。
    static func alternative(to lyrics: URL) -> URL? {
        let own = lyrics.pathExtension.lowercased()
        guard extensions.contains(own),
              Playlist.extensions.contains(where: { FileItem(url: sibling(of: lyrics, withExtension: $0)) != nil })
        else { return nil }
        return extensions.first { $0 != own }.map { sibling(of: lyrics, withExtension: $0) }
    }

    // MARK: - 読み書き

    @concurrent
    static func read(for song: URL) async -> Lyrics? {
        files(of: song).lazy.compactMap(read).first
    }

    private static func read(_ file: URL) -> Lyrics? {
        guard let size = FileItem(url: file)?.size, size <= maxSize, let data = try? Data(contentsOf: file) else { return nil }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let encodings: [String.Encoding] = isUTF16 ? [.utf16] : [.utf8, .shiftJIS, .isoLatin1]
        let text = encodings.lazy.compactMap { String(data: data, encoding: $0) }.first ?? ""
        return Lyrics(text.hasPrefix("\u{FEFF}") ? String(text.unicodeScalars.dropFirst()) : text)
    }

    /// ファイルに書く内容。Rockbox で文字化けしないように、先頭に印を付ける。
    static func contents(of lyrics: Lyrics) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data((lyrics.text + "\n").utf8)
    }

    static func location(of lyrics: Lyrics, for song: URL) -> URL {
        sibling(of: song, withExtension: fileExtension(for: lyrics))
    }

    /// 歌詞を書き込む。いまある歌詞は、Mac ではゴミ箱に移し、iPod では消す。
    /// - Parameter lyrics: `nil` なら、歌詞を消す。
    @concurrent
    static func save(_ lyrics: Lyrics?, for song: URL, in place: Place) async throws {
        guard FileItem(url: song) != nil else { throw Errno.noSuchFileOrDirectory }
        let old = files(of: song)
        guard let lyrics else {
            for file in old { try place.remove(file) }
            return place.flush()
        }
        let target = location(of: lyrics, for: song)
        try place.write(contents(of: lyrics), to: target) {
            if place.kind == .library { for file in old { try place.remove(file) } }
        }
        // `.lrc` が残っていると、Rockbox は新しい `.txt` を読まない
        if place.kind == .device {
            for file in old where file.path != target.path { try place.remove(file) }
        }
        place.flush()
    }
}
