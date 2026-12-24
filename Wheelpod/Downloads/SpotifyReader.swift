import Foundation

/// Spotify の曲、アルバム、プレイリストのリンク。
nonisolated struct SpotifyLink: Equatable, Sendable {
    enum Kind: String {
        case track, album, playlist
    }

    let kind: Kind
    let id: String

    /// 「/intl-ja/track/…」のように、前に何か付いていることもある。
    init?(_ link: URL) {
        guard Self.isSpotify(link) else { return nil }
        let parts = link.pathComponents
        for (name, id) in zip(parts, parts.dropFirst()) {
            guard let kind = Kind(rawValue: name), id.wholeMatch(of: /[A-Za-z0-9]{22}/) != nil else { continue }
            self.kind = kind
            self.id = id
            return
        }
        return nil
    }

    /// 短いリンクや、対応していない種類のリンクも含めて、Spotify のものか。
    static func isSpotify(_ link: URL) -> Bool {
        let host = link.host()?.lowercased() ?? ""
        return ["spotify.com", "spotify.link", "spotify.app.link"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Spotify にある曲。音は取れないので、曲名などだけを使う。
nonisolated struct SpotifySong: Sendable {
    let id: String
    var tags: SongTags
    /// 長さ（秒）。
    let duration: Double?
    var cover: URL?
    /// アルバム名などを、まだ調べていないか。
    var needsDetails: Bool
}

/// Spotify の公開ページから、曲名などを読み取る。ログインはいらない。
///
/// 決まった使い方が公開されているわけではないので、Spotify の変更で読めなくなることがある。
nonisolated struct SpotifyReader: Sendable {
    private static let changed = FileProblem(
        name: "Spotify",
        reason: "Spotify のページを読み取れませんでした。Spotify の変更に、Wheelpod が追い付いていない可能性があります。"
            + "曲は、YouTube などのリンクから取り込めます。"
    )

    var server = URL(string: "https://open.spotify.com")!

    /// - Returns: 読み取れた曲と、本当の曲の数。プレイリストは、先頭の100曲までしか読み取れない。
    @concurrent
    func songs(of link: URL) async throws -> (songs: [SpotifySong], totalCount: Int) {
        var spotifyLink = SpotifyLink(link)
        if spotifyLink == nil, link.host() != "open.spotify.com" {
            // 短いリンクは、開くと元のリンクに移る
            let opened = try await URLSession.shared.patientData(for: URLRequest(url: link, timeoutInterval: 20)).url
            spotifyLink = opened.flatMap { SpotifyLink($0) }
        }
        guard let spotifyLink else {
            throw FileProblem(name: "Spotify", reason: "Spotify のリンクは、曲、アルバム、プレイリストだけに対応しています。")
        }
        return try await songs(of: spotifyLink)
    }

    private func songs(of link: SpotifyLink) async throws -> (songs: [SpotifySong], totalCount: Int) {
        // ほかのサイトに貼り付けるためのページには、曲の一覧がそのまま入っている
        let page = try await page("embed/\(link.kind.rawValue)/\(link.id)")
        guard let start = page.range(of: #"id="__NEXT_DATA__""#),
              let open = page.range(of: ">", range: start.upperBound..<page.endIndex),
              let close = page.range(of: "</script>", range: open.upperBound..<page.endIndex),
              let content = try? JSONDecoder().decode(Embed.self, from: Data(page[open.upperBound..<close.lowerBound].utf8))
        else { throw Self.changed }
        guard content.props.pageProps.status != 404 else { throw Self.missing }
        guard let entity = content.props.pageProps.state?.data.entity else { throw Self.changed }

        let cover = (entity.visualIdentity?.image ?? []).max { ($0.maxWidth ?? 0) < ($1.maxWidth ?? 0) }?.url
        if link.kind == .track {
            guard let title = entity.name ?? entity.title else { throw Self.changed }
            let song = SpotifySong(
                id: link.id, tags: Self.tags(title: title, artists: (entity.artists ?? []).map(\.name)),
                duration: entity.duration.map { $0 / 1000 }, cover: cover, needsDetails: true
            )
            return ([song], 1)
        }

        guard let tracks = entity.trackList else { throw Self.changed }
        // 曲のほかに、ポッドキャストが入っていることもある
        var songs = tracks.compactMap { track -> SpotifySong? in
            let parts = track.uri.split(separator: ":")
            guard parts.count == 3, parts[1] == "track" else { return nil }
            // 名前の中の「, 」と区別できるように、アーティストの間には特別な空白が使われている
            let artists = (track.subtitle ?? "").components(separatedBy: ",\u{A0}")
            return SpotifySong(
                id: String(parts[2]), tags: Self.tags(title: track.title, artists: artists),
                duration: track.duration.map { $0 / 1000 }, needsDetails: link.kind == .playlist
            )
        }
        var totalCount = songs.count
        if link.kind == .album {
            let details = try? await details("album/\(link.id)")
            for index in songs.indices {
                songs[index].cover = cover
                songs[index].tags.album = entity.name ?? entity.title ?? ""
                songs[index].tags.albumArtist = Self.albumArtist(
                    (entity.subtitle ?? "").replacing("\u{A0}", with: " "), for: songs[index].tags
                )
                songs[index].tags.track = "\(index + 1)"
                songs[index].tags.year = Self.year(in: details)
            }
        } else if tracks.count >= 100, let count = try? await details("playlist/\(link.id)")["music:song_count"].flatMap({ Int($0) }) {
            totalCount += max(0, count - tracks.count)
        }
        try Task.checkCancellation()
        return (songs, totalCount)
    }

    /// 曲のページで、アルバム名、トラック番号、年、ジャケットを調べて足す。
    @concurrent
    func addingDetails(to song: SpotifySong) async throws -> SpotifySong {
        var song = song
        let details = try await details("track/\(song.id)")
        // 「アーティスト · アルバム · 曲 · 2021」
        guard let artists = details["music:musician_description"], let description = details["og:description"],
              description.hasPrefix(artists + " · ")
        else { throw Self.changed }
        let album = description.dropFirst(artists.count + 3).components(separatedBy: " · ").dropLast(2)
        song.tags.album = album.joined(separator: " · ")
        song.tags.track = details["music:album:track"] ?? ""
        song.tags.year = Self.year(in: details)
        song.cover = song.cover ?? details["og:image"].flatMap { URL(string: $0) }
        song.needsDetails = false
        return song
    }

    // MARK: - 曲名など

    private static func tags(title: String, artists: [String]) -> SongTags {
        // 何人かの曲が、人の組み合わせごとに別のフォルダに分かれないようにする
        SongTags(title: title, artist: artists.joined(separator: ", "), albumArtist: artists.count > 1 ? artists[0] : "")
    }

    /// アーティストと同じなら、空にする。
    private static func albumArtist(_ albumArtist: String, for tags: SongTags) -> String {
        albumArtist == tags.artist ? "" : albumArtist
    }

    private static func year(in details: [String: String]?) -> String {
        String(details?["music:release_date"]?.prefix(4) ?? "")
    }

    // MARK: - ページ

    private static let missing = FileProblem(name: "Spotify", reason: "Spotify で見つかりません。削除されたか、公開されていません。")

    private struct Embed: Decodable {
        struct Props: Decodable { let pageProps: PageProps }
        struct PageProps: Decodable {
            let status: Int?
            let state: State?
        }
        struct State: Decodable { let data: Content }
        struct Content: Decodable { let entity: Entity }
        struct Entity: Decodable {
            let name: String?
            let title: String?
            let subtitle: String?
            let artists: [Artist]?
            /// 長さ（ミリ秒）。
            let duration: Double?
            let visualIdentity: VisualIdentity?
            let trackList: [Track]?
        }
        struct Artist: Decodable { let name: String }
        struct VisualIdentity: Decodable { let image: [Picture]? }
        struct Picture: Decodable {
            let url: URL
            let maxWidth: Int?
        }
        struct Track: Decodable {
            let uri: String
            let title: String
            let subtitle: String?
            let duration: Double?
        }

        let props: Props
    }

    private func page(_ path: String) async throws -> String {
        var request = URLRequest(url: server.appending(path: path), timeoutInterval: 20)
        // 日本の曲やアーティストの名前を、日本語で受け取る
        request.setValue("ja", forHTTPHeaderField: "Accept-Language")
        let (data, status, _) = try await URLSession.shared.patientData(for: request)
        switch status {
        case 200: return String(decoding: data, as: UTF8.self)
        case 404: throw Self.missing
        case 429: throw FileProblem(name: "Spotify", reason: "アクセスを一時的に断られました。時間をおいて、もう一度試してください。")
        default: throw FileProblem(name: "Spotify", reason: "Spotify から、情報を取得できませんでした（HTTP \(status)）。")
        }
    }

    /// ページの初めに書いてある、`<meta property="名前" content="値">` の一覧。
    private func details(_ path: String) async throws -> [String: String] {
        let page = try await page(path)
        let head = page.range(of: "</head>").map { page[..<$0.lowerBound] } ?? page[...]
        return head.matches(of: /<meta (?:property|name)="([^"]*)" content="([^"]*)"/).reduce(into: [:]) { details, match in
            let name = String(match.1)
            guard details[name] == nil else { return }
            details[name] = [("&quot;", "\""), ("&#x27;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
                .reduce(String(match.2)) { $0.replacing($1.0, with: $1.1) }
        }
    }
}
