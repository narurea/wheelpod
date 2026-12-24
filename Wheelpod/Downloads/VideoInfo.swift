import Foundation

/// リンクの先にある動画や曲について、yt-dlp が調べたこと。
nonisolated struct VideoInfo: Sendable {
    /// yt-dlp の出力そのまま。ダウンロードするときに、もう一度渡す。
    let json: Data
    /// 同じ動画かどうかを見分けるためのもの。
    let id: String
    /// 動画のページ。
    let link: URL?
    let title: String
    let channel: String
    /// 長さ（秒）。
    let duration: Double?
    let thumbnail: URL?
    /// 配信中か、配信や公開の前か。
    let isLive: Bool
    /// 再生リストの曲の数。
    let playlistCount: Int?
    let guessedTags: SongTags

    /// yt-dlp が出力した JSON を読み取る。分からない項目や、形の違う項目は、ないものとして扱う。
    init?(json: Data) {
        guard let fields = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let name = fields["id"] as? String
        else { return nil }
        self.json = json
        // サイトが違うと、同じ名前のことがある
        id = [fields["webpage_url"] as? String ?? "", name].joined(separator: " ")
        link = (fields["webpage_url"] as? String).flatMap { URL(string: $0) }
        title = fields["title"] as? String ?? name
        channel = fields["channel"] as? String ?? fields["uploader"] as? String ?? ""
        duration = fields["duration"] as? Double
        thumbnail = (fields["thumbnail"] as? String).flatMap { URL(string: $0) }
        isLive = ["is_live", "is_upcoming"].contains(fields["live_status"] as? String)
        playlistCount = fields["playlist_count"] as? Int ?? fields["n_entries"] as? Int
        guessedTags = SongTags(guessedFrom: fields, title: title, channel: channel)
    }
}

nonisolated private extension SongTags {
    init(guessedFrom fields: [String: Any], title: String, channel: String) {
        func text(_ key: String) -> String? { fields[key] as? String }
        func number(_ key: String) -> String? { (fields[key] as? Int).map { "\($0)" } }

        let artists = fields["artists"] as? [String] ?? text("artist").map { [$0] } ?? []
        if let track = text("track"), let mainArtist = artists.first {
            // YouTube Music などでは、正しい情報が付いている
            self.init(
                title: track, artist: artists.joined(separator: ", "), albumArtist: artists.count > 1 ? mainArtist : ""
            )
        } else {
            self.init(guessedFrom: title, channel: channel)
        }
        album = text("album") ?? ""
        if let albumArtist = text("album_artist"), albumArtist != artist { self.albumArtist = albumArtist }
        // release_year は、再発売された年のことがある
        year = text("release_date").map { String($0.prefix(4)) } ?? number("release_year") ?? ""
        track = number("track_number") ?? ""

        // YouTube Music のアルバムは、この文字で始まる再生リストになっている
        if text("playlist_id")?.hasPrefix("OLAK5uy_") == true {
            if album.isEmpty, let playlist = text("playlist_title") {
                album = playlist.replacing(/^Album\s+-\s+/, with: "")
            }
            if track.isEmpty { track = number("playlist_index") ?? "" }
        }
    }
}

nonisolated extension SongTags {
    /// 動画の題名とチャンネル名から、曲名とアーティストを推測する。
    init(guessedFrom videoTitle: String, channel: String) {
        let text = Self.removingNoise(from: videoTitle)
        if let match = text.firstMatch(of: /^([^「『]+?)\s+[-–—]\s+(.+)$/) {
            // アーティスト - 曲名
            artist = Self.removingNoise(from: String(match.1))
            title = String(match.2)
        } else if let match = text.firstMatch(of: /^(.+?)\s*[「『](.+?)[」』]/) {
            // アーティスト「曲名」
            artist = Self.removingNoise(from: String(match.1))
            title = String(match.2)
        } else if let match = text.firstMatch(of: /^(.+?)(?:\s+\/\s+|\s*／\s*)(.+)$/) {
            // 曲名 / アーティスト
            title = String(match.1)
            artist = Self.removingNoise(from: String(match.2))
        } else {
            title = text
            artist = Self.artist(fromChannel: channel)
        }
        if let match = title.wholeMatch(of: /[「『](.+)[」』]/) { title = String(match.1) }
    }

    /// 「(Official Video)」や「【MV】」のような、曲名ではないところを除く。
    private static func removingNoise(from text: String) -> String {
        let brackets = /\s*[(（\[［【〔]([^()（）\[\]［］【】〔〕]*)[)）\]］】〕]\s*/
        let words = /official|オフィシャル|公式|music\s*video|ミュージックビデオ|lyric|歌詞付|visuali[sz]er|\bm\/?v\b|\bpv\b|\baudio\b|\bh[dq]\b|\b4k\b/
            .ignoresCase()
        let ending = /[\s\-–—|｜\/]*\b(?:official\s*(?:music\s*)?(?:video|audio)|music\s*video|lyric\s*video|music\s*clip|m\/?v)\W*$/
            .ignoresCase()
        var result = text.replacing(brackets) { match in
            match.1.contains(words) ? " " : String(match.0)
        }
        result.replace(ending, with: "")
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? text : result
    }

    private static func artist(fromChannel channel: String) -> String {
        let ending = /[\s\-–—]*(?:topic|vevo|(?:official|オフィシャル|公式)?\s*(?:youtube\s*)?(?:channel|チャンネル)|official|オフィシャル|公式)$/
            .ignoresCase()
        let name = removingNoise(from: channel)
        let result = name.replacing(ending, with: "")
        return result.isEmpty ? name : result
    }
}
