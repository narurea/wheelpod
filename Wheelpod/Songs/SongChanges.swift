import Foundation

/// 曲の情報の、変えるところだけ。
nonisolated struct SongChanges: Sendable {
    enum Field: CaseIterable, Sendable {
        case title, artist, album, albumArtist, track, year
    }

    /// 新しい値。空なら、その項目を消す。
    var texts: [Field: String] = [:]
    /// 新しいジャケット（JPEG）。
    var artwork: Data?

    var isEmpty: Bool { texts.isEmpty && artwork == nil }
}

nonisolated extension SongChanges {
    /// - Parameter edited: `SongTags.editable` を、ユーザーが直したもの。
    init(from original: SongTags, to edited: SongTags, artwork: Data? = nil) {
        self.artwork = artwork
        var new = edited.trimmed
        // 元からなければ、アーティストと同じ名前をわざわざ書き込まない
        if !original.albumArtist.isEmpty { new.albumArtist = new.groupingArtist }
        for field in Field.allCases where new[field] != original[field] {
            texts[field] = new[field]
        }
    }
}

nonisolated extension SongTags {
    /// 入力欄に出す形。アルバムアーティストがアーティストと同じなら空にして、アーティストを直すと一緒に変わるようにする。
    var editable: SongTags {
        var tags = self
        if albumArtist == artist { tags.albumArtist = "" }
        return tags
    }

    subscript(field: SongChanges.Field) -> String {
        switch field {
        case .title: title
        case .artist: artist
        case .album: album
        case .albumArtist: albumArtist
        case .track: track
        case .year: year
        }
    }
}
