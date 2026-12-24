import Foundation

/// 歌詞のサイト LRCLIB で、歌詞を探す。
nonisolated struct LyricsSearch: Sendable {
    /// 長さがこれより違うと、別の録音で、時刻が合わないとみなす（秒）。
    private static let maxTimingDifference = 3.0

    var server = URL(string: "https://lrclib.net")!

    private struct Song: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// - Parameter duration: 曲の長さ（秒）。
    /// - Returns: 見つからなければ `nil`。
    @concurrent
    func find(_ tags: SongTags, duration: Double?) async throws -> Lyrics? {
        let title = Self.mainTitle(of: tags.title)
        guard !Self.key(title).isEmpty, !Self.key(tags.artist).isEmpty else { return nil }
        func difference(_ song: Song) -> Double {
            guard let duration, let other = song.duration else { return .infinity }
            return abs(duration - other)
        }
        var songs = try await search(title: title, artist: tags.artist).filter { Self.isSameArtist($0.artistName ?? "", tags.artist) }
        if songs.isEmpty, duration != nil, Self.eastAsianShare(of: tags.artist) > 0 {
            // アーティスト名が、ローマ字で登録されていることがある。
            // 同じ名前の別の曲と間違えないように、この曲名の曲を出しているのが1組だけで、長さも合うときだけ使う
            let others = try await search(title: title, artist: nil)
            let artists = Set(others.map { Set(($0.artistName ?? "").lowercased().split(separator: " ")) })
            if artists.count == 1, Self.eastAsianShare(of: others[0].artistName ?? "") == 0 {
                songs = others.filter { difference($0) <= Self.maxTimingDifference }
            }
        }
        songs = Self.inOriginalScript(songs, of: tags)
        let nearest = songs.sorted { difference($0) < difference($1) }
        for song in nearest where difference(song) <= Self.maxTimingDifference {
            if let lyrics = song.syncedLyrics.flatMap({ Lyrics($0) }), lyrics.isSynced { return lyrics }
        }
        // 動画などで長さが違うときも、歌詞の文は同じ
        return nearest.lazy
            .filter { $0.instrumental != true }
            .compactMap { ($0.plainLyrics ?? $0.syncedLyrics).flatMap { Lyrics($0) }?.withoutTimes }
            .first
    }

    /// 同じ曲名の曲を探す。
    private func search(title: String, artist: String?) async throws -> [Song] {
        var query = [URLQueryItem(name: "track_name", value: title)]
        if let artist { query.append(URLQueryItem(name: "artist_name", value: artist)) }
        let url = server.appending(path: "api/search").appending(queryItems: query)
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Wheelpod", forHTTPHeaderField: "User-Agent")
        var (data, response) = try await URLSession.shared.data(for: request)
        // 続けて探しすぎると、しばらく断られる
        for _ in 0..<2 {
            guard let refusal = response as? HTTPURLResponse, refusal.statusCode == 429 else { break }
            let delay = refusal.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
            try await Task.sleep(for: .seconds(min(max(delay, 1), 10)))
            (data, response) = try await URLSession.shared.data(for: request)
        }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw FileProblem(name: "LRCLIB", reason: "歌詞のサイトから、情報を取得できませんでした（HTTP \(status)）。")
        }
        return try JSONDecoder().decode([Song].self, from: data).filter {
            Self.key(Self.mainTitle(of: $0.trackName ?? "")) == Self.key(title)
        }
    }

    // MARK: - 歌詞の文字

    /// 日本語や韓国語の曲では、ローマ字にしたものや、訳を混ぜたものを除く。
    private static func inOriginalScript(_ songs: [Song], of tags: SongTags) -> [Song] {
        let shares = songs.map { eastAsianShare(of: $0.plainLyrics ?? $0.syncedLyrics ?? "") }
        let isEastAsian = eastAsianShare(of: tags.title + tags.artist) > 0 || shares.count { $0 > 0.3 } * 2 > songs.count
        guard isEastAsian, let highest = shares.max() else { return songs }
        // 英語の多い曲もあるので、いちばん多いものと比べる
        return zip(songs, shares).filter { $1 * 2 >= highest }.map(\.0)
    }

    /// 文字のうち、かな、漢字、ハングルの割合。
    private static func eastAsianShare(of text: String) -> Double {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let count = letters.count { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) }
        return letters.isEmpty ? 0 : Double(count) / Double(letters.count)
    }

    // MARK: - 同じ曲かどうか

    /// 「(feat. だれか)」や「(Live)」などを除いた曲名。
    static func mainTitle(of title: String) -> String {
        let main = title
            .replacing(/\s*[(（\[［【〔〈~～〜][^()（）\[\]［］【】〔〕〈〉~～〜]*[)）\]］】〕〉~～〜]/, with: "")
            .replacing(/\s+(?:feat|ft)\.?\s.*$/.ignoresCase(), with: "")
        return key(main).isEmpty ? title : main
    }

    /// 大文字と小文字、全角と半角、記号や空白の違いをなくしたもの。
    static func key(_ text: String) -> String {
        String(String.UnicodeScalarView(
            text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
                .filter { $0.properties.isAlphabetic || $0.properties.numericType != nil }
        ))
    }

    /// 「A, B」と「A」のように、一部だけが書いてあることもある。
    private static func isSameArtist(_ first: String, _ second: String) -> Bool {
        let (first, second) = (key(first), key(second))
        return !first.isEmpty && !second.isEmpty && (first.contains(second) || second.contains(first))
    }
}
