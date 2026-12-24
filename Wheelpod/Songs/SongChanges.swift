import Foundation

/// 曲の情報の、変えるところだけ。
nonisolated struct SongChanges: Sendable {
    enum Field: CaseIterable, Sendable {
        case title, artist, album, albumArtist, track, year

        fileprivate var keyPath: WritableKeyPath<SongTags, String> {
            switch self {
            case .title: \.title
            case .artist: \.artist
            case .album: \.album
            case .albumArtist: \.albumArtist
            case .track: \.track
            case .year: \.year
            }
        }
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

/// 1曲か何曲かの入力欄で、変えたところ。
nonisolated struct SongEdit: Sendable {
    var texts: [SongChanges.Field: String] = [:]
    var artwork: Data?

    var isEmpty: Bool { texts.isEmpty && artwork == nil }

    /// `tags` の曲で、変えるところ。もう同じ値になっている項目は含めない。
    func changes(from tags: SongTags) -> SongChanges {
        var edited = tags.editable
        for (field, text) in texts { edited[field] = text }
        var changes = SongChanges(from: tags, to: edited, artwork: artwork)
        // 直していない欄は、前後の空白もそのままにする。アルバムアーティストは、アーティストと一緒に変わることがある
        changes.texts = changes.texts.filter { field, _ in
            texts[field] != nil || field == .albumArtist && texts[.artist] != nil
        }
        return changes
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
        get { self[keyPath: field.keyPath] }
        set { self[keyPath: field.keyPath] = newValue }
    }
}
