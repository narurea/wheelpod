import Foundation

/// 曲名などから、その曲の音を取れる動画を YouTube で探す。
nonisolated struct VideoSearch: Sendable {
    struct Result: Sendable {
        /// 曲名、アーティスト、長さが全部合うもの。
        let best: VideoInfo?
        /// 選べる動画。合いそうなものから順に並べる。
        let candidates: [VideoInfo]
    }

    /// 長さがこれより違うと、別の録音とみなす（秒）。
    private static let maxDifference = 4.0

    var music = URL(string: "https://music.youtube.com")!
    /// YouTube で探すときに、yt-dlp に渡すもの。
    var youtube: @Sendable (_ words: String) -> String = { "ytsearch8:" + $0 }

    /// - Parameter duration: 曲の長さ（秒）。
    @concurrent
    func find(_ tags: SongTags, duration: Double?, with tools: Toolbox) async throws -> Result {
        let words = Self.words(for: tags)
        var songs: [VideoInfo] = []
        var failure: (any Error)?
        do {
            songs = try await searchMusic(words)
        } catch {
            try Task.checkCancellation()
            failure = error
        }

        func difference(_ video: VideoInfo) -> Double {
            guard let duration, let other = video.duration else { return .infinity }
            return abs(duration - other)
        }
        let album = LyricsSearch.key(tags.album)
        let ranked = songs
            .map { video in
                let found = video.guessedTags
                let matches = [
                    Self.isSameTitle(found.title, tags.title), Self.isSameArtist(found.artist, tags.artist),
                    difference(video) <= Self.maxDifference,
                ]
                return (video, matches: matches.count { $0 }, isSameAlbum: LyricsSearch.key(found.album) == album)
            }
            .filter { $0.matches >= 2 }
            // 同じ録音が何枚かのアルバムに入っていれば、同じアルバムのものにする
            .sorted { ($0.matches, $0.isSameAlbum ? 1 : 0, -difference($0.0)) > ($1.matches, $1.isSameAlbum ? 1 : 0, -difference($1.0)) }
        if let first = ranked.first, first.matches == 3 {
            return Result(best: first.0, candidates: ranked.prefix(5).map(\.0))
        }
        // 曲名が違うものは、ローマ字で登録された同じ曲のこともあるので、最後に加える
        let sameTitles = ranked.map(\.0).filter { Self.isSameTitle($0.guessedTags.title, tags.title) }
        let others = ranked.map(\.0).filter { !Self.isSameTitle($0.guessedTags.title, tags.title) }

        do {
            // ファンが上げたものやライブの映像も多いので、自動では選ばない
            let videos = try await searchYouTube(words, with: tools)
            return Result(best: nil, candidates: Self.unique(Array(sameTitles.prefix(5)) + videos + others.prefix(3)))
        } catch {
            try Task.checkCancellation()
            guard ranked.isEmpty else { return Result(best: nil, candidates: Array(sameTitles.prefix(5)) + others.prefix(3)) }
            throw failure ?? error
        }
    }

    private static func unique(_ videos: [VideoInfo]) -> [VideoInfo] {
        var ids: Set<String> = []
        return videos.filter { ids.insert($0.id).inserted }
    }

    /// 探すときの言葉。
    static func words(for tags: SongTags) -> String {
        [tags.groupingArtist, tags.title].filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - 同じ曲かどうか

    static func isSameTitle(_ first: String, _ second: String) -> Bool {
        let key = LyricsSearch.key(LyricsSearch.mainTitle(of: first))
        return !key.isEmpty && key == LyricsSearch.key(LyricsSearch.mainTitle(of: second))
            && versions(in: first) == versions(in: second)
    }

    /// 1人でも同じなら、同じとみなす。
    static func isSameArtist(_ first: String, _ second: String) -> Bool {
        second.components(separatedBy: ", ").contains { LyricsSearch.isSameArtist(first, $0) }
    }

    /// ライブやカラオケなど、同じ曲名でも音が違うことを表す言葉。
    private static func versions(in title: String) -> Set<String> {
        let english: Set = [
            "live", "remix", "instrumental", "inst", "karaoke", "vocal", "acoustic", "cover", "covered", "demo", "short",
            "english", "japanese", "korean", "chinese", "piano", "orchestra", "slowed", "sped", "nightcore", "take", "tv",
        ]
        let japanese = [
            "ライブ", "リミックス", "インスト", "カラオケ", "オフボーカル", "アコースティック", "カバー", "歌ってみた", "弾き語り",
            "デモ", "英語", "ピアノ", "オルゴール",
        ]
        let title = title.precomposedStringWithCompatibilityMapping.lowercased()
        let words = title.split { !("a"..."z").contains($0) }.map { String($0) }
        return english.intersection(words).union(japanese.filter { title.contains($0) })
    }

    // MARK: - YouTube Music

    /// YouTube Music の「曲」で探す。
    private func searchMusic(_ words: String) async throws -> [VideoInfo] {
        var request = URLRequest(url: music.appending(path: "youtubei/v1/search"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        let client = ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00", "hl": "ja", "gl": "JP"]
        // params は、結果を「曲」だけにする印
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "context": ["client": client], "query": words, "params": "EgWKAQIIAWoKEAoQAxAEEAkQBQ==",
        ] as [String: Any])
        let (data, status, _) = try await URLSession.shared.patientData(for: request)
        guard status == 200, let answer = try? JSONSerialization.jsonObject(with: data) else {
            throw FileProblem(name: "YouTube Music", reason: "YouTube Music で探せませんでした（HTTP \(status)）。")
        }
        var videos: [VideoInfo] = []
        Self.collectSongs(in: answer, into: &videos)
        return videos
    }

    /// 結果のどこに入っていても見つけられるように、全部の中を順に見る。
    private static func collectSongs(in value: Any, into videos: inout [VideoInfo]) {
        if let list = value as? [Any] {
            for item in list { collectSongs(in: item, into: &videos) }
        } else if let fields = value as? [String: Any] {
            if let row = fields["musicResponsiveListItemRenderer"] as? [String: Any] {
                if let video = song(in: row) { videos.append(video) }
            } else {
                for key in fields.keys.sorted() { collectSongs(in: fields[key]!, into: &videos) }
            }
        }
    }

    private static func song(in row: [String: Any]) -> VideoInfo? {
        typealias Fields = [String: Any]
        guard let id = (row["playlistItemData"] as? Fields)?["videoId"] as? String,
              let columns = row["flexColumns"] as? [Fields]
        else { return nil }
        let texts = columns.map { column in
            let cell = column["musicResponsiveListItemFlexColumnRenderer"] as? Fields
            return ((cell?["text"] as? Fields)?["runs"] as? [Fields] ?? []).map { run in
                let link = (run["navigationEndpoint"] as? Fields)?["browseEndpoint"] as? Fields
                return (text: run["text"] as? String ?? "", page: link?["browseId"] as? String ?? "")
            }
        }
        guard texts.count > 1, let title = texts[0].first?.text else { return nil }
        // 「アーティスト • アルバム • 3:45」
        let artists = texts[1].filter { $0.page.hasPrefix("UC") }.map(\.text)
        let link = "https://www.youtube.com/watch?v=" + id
        var fields: Fields = [
            // yt-dlp に渡すと、このリンクを調べてからダウンロードする
            "_type": "url", "ie_key": "Youtube", "id": id, "url": link, "webpage_url": link,
            "title": title, "track": title, "artists": artists.isEmpty ? [texts[1].first?.text ?? ""] : artists,
        ]
        fields["channel"] = (fields["artists"] as? [String])?.joined(separator: ", ")
        fields["album"] = texts[1].first { $0.page.hasPrefix("MPRE") }?.text
        fields["duration"] = texts[1].last.flatMap { seconds($0.text) }
        return (try? JSONSerialization.data(withJSONObject: fields)).flatMap { VideoInfo(json: $0) }
    }

    /// 「3:45」や「1:02:03」を、秒にする。
    private static func seconds(_ text: String) -> Double? {
        guard text.wholeMatch(of: /\d+(?::\d\d)+/) != nil else { return nil }
        return text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    // MARK: - YouTube

    private func searchYouTube(_ words: String, with tools: Toolbox) async throws -> [VideoInfo] {
        var videos: [VideoInfo] = []
        try await tools.runYTDLP(
            ["--flat-playlist", "--dump-json", "--ignore-errors", "--", youtube(words)], in: .temporaryDirectory
        ) { line in
            if let video = VideoInfo(json: line), !video.isLive { videos.append(video) }
        }
        return videos
    }
}
