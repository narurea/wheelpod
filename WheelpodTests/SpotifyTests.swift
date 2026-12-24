import Foundation
import Testing

struct SpotifyTextTests {
    private nonisolated static let id = "6MCjmGYlw6mQVWRFVgBRvB"

    @Test(arguments: [
        ("https://open.spotify.com/track/\(id)?si=abc", "track"),
        ("https://open.spotify.com/intl-ja/album/\(id)", "album"),
        ("https://open.spotify.com/user/someone/playlist/\(id)", "playlist"),
        ("https://open.spotify.com/artist/\(id)", nil),
        ("https://open.spotify.com/track/short", nil),
        ("https://example.com/track/\(id)", nil),
    ])
    func リンクの種類を見分ける(link: String, kind: String?) throws {
        let link = SpotifyLink(try #require(URL(string: link)))
        #expect(link?.kind.rawValue == kind)
        #expect(link == nil || link?.id == Self.id)
    }

    @Test(arguments: [
        ("https://spotify.link/abc", true), ("https://notspotify.com/abc", false), ("https://example.com/spotify", false),
    ])
    func Spotifyのリンクか見分ける(link: String, isSpotify: Bool) throws {
        let link = try #require(URL(string: link))
        #expect(SpotifyLink.isSpotify(link) == isSpotify)
    }

    @Test(arguments: [
        ("夜に駆ける", "夜に駆ける", true),
        ("ありふれた世界の果てに (feat. Awich)", "ありふれた世界の果てに", true),
        ("春が灯り - When Spring Glows", "春が灯り", true),
        ("ＡＢＣ", "abc", true),
        ("Alive", "alive (Album Ver.)", true),
        ("初恋 (オリジナル・カラオケ)", "初恋", false),
        ("Song (Instrumental)", "Song", false),
        ("Song - Live at Tokyo", "Song", false),
        ("Song (Live)", "Song - Live", true),
        ("Closer", "Golden", false),
        ("", "", false),
    ])
    func 同じ曲名か見分ける(first: String, second: String, isSame: Bool) {
        #expect(VideoSearch.isSameTitle(first, second) == isSame)
        #expect(VideoSearch.isSameTitle(second, first) == isSame)
    }

    @Test func 一人でも同じならアーティストは同じ() {
        #expect(VideoSearch.isSameArtist("村下　孝蔵", "村下孝蔵"))
        #expect(VideoSearch.isSameArtist("Awich", "YAO, Awich, CHICO CARLITO"))
        #expect(!VideoSearch.isSameArtist("しほ", "wowaka"))
    }
}

/// Spotify と YouTube Music のページの代わりに、手元だけのサーバーを使う。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(2)))
final class SpotifyTests {
    private static let ids = ["a", "b", "c"].map { String(repeating: $0, count: 22) }

    private let folder: URL
    private let library: Library
    private let downloads: DownloadList
    private let server: TestServer
    private let tools: Toolbox
    private let reader: SpotifyReader
    private let search: VideoSearch

    init() throws {
        folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
        let tools = Toolbox(bundled: try #require(testTools), updates: folder.appending(component: "Updates"))
        self.tools = tools
        library = Library(folder: folder.appending(component: "Library"), work: WorkQueue(), player: Player())
        server = try TestServer(folder: folder.appending(component: "Site"), deno: tools.deno)
        let address = try #require(URL(string: server.address))
        reader = SpotifyReader(server: address)
        search = VideoSearch(music: address, youtube: { _ in "\(address)/one.wav" })
        downloads = DownloadList(
            library: library, tools: { tools }, lyricsSearch: LyricsSearch(server: address), spotify: reader, videoSearch: search,
            defaults: try defaults(for: folder)
        )
        for name in ["one.wav", "two.wav"] { try server.add(TestServer.tone, as: name) }
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Spotify のページ

    @Test func アルバムを読み取る() async throws {
        try addList("album", name: "本 & 本", subtitle: "だれか", tracks: [track(0, "一曲目"), track(1, "二曲目", by: "だれか,\u{A0}Tyler, The Creator")])
        try addPage("album/\(Self.ids[0])", ["music:release_date": "2021-01-06"])
        let (songs, totalCount) = try await reader.songs(of: link("album"))
        #expect(totalCount == 2)
        #expect(songs.map(\.tags) == [
            SongTags(title: "一曲目", artist: "だれか", album: "本 & 本", track: "1", year: "2021"),
            SongTags(
                title: "二曲目", artist: "だれか, Tyler, The Creator", album: "本 & 本", albumArtist: "だれか", track: "2", year: "2021"
            ),
        ])
        #expect(songs.map(\.duration) == [2, 2])
        #expect(songs.allSatisfy { !$0.needsDetails && $0.cover?.lastPathComponent == "large.png" })
    }

    @Test func プレイリストは_読み取れなかった曲の数も分かる() async throws {
        let podcast = ["uri": "spotify:episode:\(Self.ids[2])", "title": "番組"] as [String: Any]
        try addList("playlist", name: "作業用", subtitle: "Spotify", tracks: [podcast] + (0..<99).map { _ in track(0, "曲") })
        try addPage("playlist/\(Self.ids[0])", ["music:song_count": "150"])
        let (songs, totalCount) = try await reader.songs(of: link("playlist"))
        #expect(songs.count == 99)
        #expect(totalCount == 149)
        #expect(songs.allSatisfy { $0.tags.album.isEmpty && $0.needsDetails })
    }

    @Test func 曲のページから_アルバム名などを読み取る() async throws {
        try addEntity("track", [
            "name": "曲", "artists": [["name": "A & B"], ["name": "C"]], "duration": 2000,
            "visualIdentity": ["image": [["url": "\(server.address)/large.png", "maxWidth": 640]]],
        ])
        try addPage("track/\(Self.ids[0])", [
            "og:description": "A &amp; B, C · 前 · 後 · 曲 · 2021", "music:musician_description": "A &amp; B, C",
            "music:album:track": "8", "music:release_date": "2021-01-06",
        ])
        let song = try #require(try await reader.songs(of: link("track")).songs.first)
        #expect(song.tags == SongTags(title: "曲", artist: "A & B, C", albumArtist: "A & B"))
        #expect(song.needsDetails)
        let detailed = try await reader.addingDetails(to: song)
        #expect(detailed.tags == SongTags(
            title: "曲", artist: "A & B, C", album: "前 · 後", albumArtist: "A & B", track: "8", year: "2021"
        ))
        #expect(!detailed.needsDetails)
    }

    @Test func 読み取れないときは_理由が分かる() async throws {
        func reason(_ kind: String) async throws -> String? {
            let link = try link(kind)
            return await #expect(throws: FileProblem.self) { try await self.reader.songs(of: link) }?.reason
        }
        #expect(try await reason("track") == "Spotify で見つかりません。削除されたか、公開されていません。")
        try write(#"<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"status":404}}}</script>"#, "embed/album/\(Self.ids[0])")
        #expect(try await reason("album") == "Spotify で見つかりません。削除されたか、公開されていません。")
        try write("<html>新しいページ</html>", "embed/playlist/\(Self.ids[0])")
        #expect(try await reason("playlist")?.hasPrefix("Spotify のページを読み取れませんでした。") == true)
        #expect(try await reason("artist") == "Spotify のリンクは、曲、アルバム、プレイリストだけに対応しています。")
    }

    // MARK: - YouTube での検索

    @Test func 全部合う動画だけを自動で選ぶ() async throws {
        try addMusic([
            ("k", "曲 (カラオケ)", "だれか", "カラオケ集", "3:20"), ("s", "曲", "だれか", "シングル", "3:20"),
            ("x", "曲", "だれか", "アルバム", "3:22"), ("o", "曲", "ほかの人", "アルバム", "3:20"), ("n", "違う曲", "だれか", "", "9:00"),
        ])
        let tags = SongTags(title: "曲", artist: "だれか", album: "アルバム")
        let found = try await search.find(tags, duration: 200, with: tools)
        #expect(found.best?.link?.absoluteString == "https://www.youtube.com/watch?v=x")
        #expect(found.best?.duration == 202)
        #expect(found.candidates.map(\.title) == ["曲", "曲", "曲", "曲 (カラオケ)"])

        // 長さが違うときは、YouTube でも探して、選んでもらう
        let other = try await search.find(tags, duration: 300, with: tools)
        #expect(other.best == nil)
        #expect(other.candidates.map(\.title) == ["曲", "曲", "one"])
    }

    @Test func YouTubeMusicで探せなくても_YouTubeで探す() async throws {
        let found = try await search.find(SongTags(title: "曲", artist: "だれか"), duration: 2, with: tools)
        #expect(found.best == nil)
        #expect(found.candidates.map(\.title) == ["one"])
    }

    // MARK: - 一覧に加えてからダウンロードするまで

    @Test func 合わない曲は_動画を選ぶまでダウンロードしない() async throws {
        try addList("album", name: "本", subtitle: "だれか", tracks: [track(0, "一曲目"), track(1, "二曲目")])
        try addPage("album/\(Self.ids[0])", ["music:release_date": "2021-01-06"])
        try addMusic([("x", "一曲目", "だれか", "本", "0:02")])
        try server.add(TestServer.picture, as: "large.png")
        downloads.add([try link("album")])
        try await wait { self.downloads.lookups.isEmpty }

        #expect(downloads.items.map(\.canStart) == [true, false])
        #expect(downloads.items.allSatisfy { $0.canEdit })
        let report = try #require(downloads.queue.reports.first)
        #expect(report.title == "Spotify の 2 曲を一覧に加えました")
        #expect(report.message?.hasPrefix("1 曲は、合う動画がはっきりしませんでした。") == true)

        let item = downloads.items[1]
        downloads.start([item])
        #expect(!downloads.queue.isBusy)
        downloads.choose(try #require(item.candidates.first { $0.title == "one" }), for: item)
        #expect(item.canStart)
        downloads.choose(try #require(URL(string: "\(server.address)/two.wav")), for: item)
        #expect(!item.canStart)
        try await wait { item.canStart }
        #expect(item.video?.title == "two")

        // 使えないリンクなら、前に選んだ動画のままにする
        downloads.choose(try #require(URL(string: "\(server.address)/missing.mp3")), for: item)
        try await wait { item.canStart }
        #expect(item.video?.title == "two")

        downloads.start([item])
        try await wait { item.finished != nil && !self.downloads.queue.isBusy }
        let album = library.browser.place.musicFolder.appending(path: "だれか/本")
        #expect(try FileItem.contents(of: album).map(\.name) == ["02 二曲目.m4a", "cover.jpg"])
    }

    @Test func 途中でやめると_探していた曲は残さない() async throws {
        let tracks = (0..<3).map { track($0, "曲\($0)") }
        try addList("playlist", name: "作業用", subtitle: "だれか", tracks: tracks)
        downloads.add([try link("playlist")])
        try await wait { !self.downloads.items.isEmpty || self.downloads.lookups.isEmpty }
        #expect(downloads.items.count == 3)
        downloads.cancel(try #require(downloads.lookups.first))
        try await wait { self.downloads.lookups.isEmpty }
        #expect(downloads.items.isEmpty)
    }

    // MARK: - 道具

    private func link(_ kind: String) throws -> URL {
        try #require(URL(string: "https://open.spotify.com/\(kind)/\(Self.ids[0])"))
    }

    private func track(_ index: Int, _ title: String, by artist: String = "だれか") -> [String: Any] {
        ["uri": "spotify:track:\(Self.ids[index])", "title": title, "subtitle": artist, "duration": 2000]
    }

    private func addList(_ kind: String, name: String, subtitle: String, tracks: [[String: Any]]) throws {
        let pictures = [["url": "\(server.address)/small.png", "maxWidth": 64], ["url": "\(server.address)/large.png", "maxWidth": 640]]
        try addEntity(kind, [
            "name": name, "subtitle": subtitle, "trackList": tracks, "visualIdentity": ["image": pictures],
        ])
    }

    private func addEntity(_ kind: String, _ entity: [String: Any]) throws {
        let content = ["props": ["pageProps": ["state": ["data": ["entity": entity]]]]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: content), as: UTF8.self)
        try write(
            #"<html><script id="__NEXT_DATA__" type="application/json">\#(json)</script></html>"#, "embed/\(kind)/\(Self.ids[0])"
        )
    }

    private func addPage(_ path: String, _ details: [String: String]) throws {
        let tags = details.map { #"<meta name="\#($0)" content="\#($1)"/>"# }.joined()
        try write("<html><head>\(tags)</head></html>", path)
    }

    private func addMusic(_ songs: [(id: String, title: String, artist: String, album: String, length: String)]) throws {
        func run(_ text: String, _ page: String = "") -> [String: Any] {
            ["text": text, "navigationEndpoint": ["browseEndpoint": ["browseId": page]]]
        }
        let rows = songs.map { song in
            let columns = [[run(song.title)], [run(song.artist, "UC1"), run(" • "), run(song.album, "MPRE1"), run(" • "), run(song.length)]]
            return ["musicResponsiveListItemRenderer": [
                "playlistItemData": ["videoId": song.id],
                "flexColumns": columns.map { ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": $0]]] },
            ] as [String: Any]]
        }
        let answer = String(decoding: try JSONSerialization.data(withJSONObject: ["contents": rows]), as: UTF8.self)
        try write(answer, "youtubei/v1/search")
    }

    private func write(_ text: String, _ path: String) throws {
        let file = server.folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func wait(until condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }
}
