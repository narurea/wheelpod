import Foundation

/// 曲のファイルに書き込む、曲名など。
nonisolated struct SongTags: Equatable, Sendable {
    var title = ""
    var artist = ""
    var album = ""
    /// 空なら、アーティストと同じ。
    var albumArtist = ""
    var track = ""
    var year = ""
}

nonisolated extension SongTags {
    /// 名前の長さの上限（UTF-8 のバイト数）。
    ///
    /// 「/Music/アーティスト/アルバム/曲名.m4a」が、Rockbox で開ける長さに必ず収まるように決めている。
    private static let maxFolderLength = 72
    private static let maxFileLength = 100
    /// 動画は `Videos` のすぐ下に置くので、長くてもよい。
    private static let maxVideoFileLength = 200

    /// アルバムをまとめるアーティスト。
    var groupingArtist: String { albumArtist.isEmpty ? artist : albumArtist }

    /// 前後の空白を除いたもの。
    var trimmed: SongTags {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return SongTags(
            title: trim(title), artist: trim(artist), album: trim(album),
            albumArtist: trim(albumArtist), track: trim(track), year: trim(year)
        )
    }

    /// `Music` の中での置き場所。
    func location(withExtension fileExtension: String) -> [String] {
        var folders = [groupingArtist.isEmpty ? "不明なアーティスト" : groupingArtist]
        if !album.isEmpty { folders.append(album) }
        // iPod のファイル画面でも、アルバムの順に並ぶようにする
        let number = Int(track.prefix { $0.isWholeNumber }).map { ($0 < 10 ? "0" : "") + "\($0) " } ?? ""
        return folders.map { Self.fileName(from: $0, maxLength: Self.maxFolderLength) }
            + [Self.fileName(from: number + title, maxLength: Self.maxFileLength) + "." + fileExtension]
    }

    /// `Videos` の中での名前。
    func videoFileName(withExtension fileExtension: String) -> String {
        Self.fileName(from: title, maxLength: Self.maxVideoFileLength) + "." + fileExtension
    }

    private static func fileName(from name: String, maxLength: Int) -> String {
        // 「.」で始まると、隠しファイルになって一覧に出ない
        PortableName.make(from: name.hasPrefix(".") ? "．" + name.dropFirst() : name, maxLength: maxLength)
    }
}
