import Foundation
import Testing

/// 本物の yt-dlp と ffmpeg で、手元だけのサーバーから曲を取り込んで確かめる。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(2)))
nonisolated final class DownloadTests: Sendable {
    private let folder: URL
    private let library: Place
    private let tools: Toolbox
    private let server: TestServer

    init() throws {
        folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
        library = Place(kind: .library, root: folder.appending(component: "Library"))
        tools = Toolbox(bundled: try #require(testTools), updates: folder.appending(component: "Updates"))
        server = try TestServer(folder: folder.appending(component: "Site"), deno: tools.deno)
        try server.add(TestServer.tone, as: "tone.wav")
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @concurrent @Test func リンクの曲を調べて_変換して置く() async throws {
        let (videos, problems) = try await read("\(server.address)/tone.wav")
        #expect(problems.isEmpty)
        let video = try #require(videos.first)
        #expect(video.title == "tone")

        var tags = SongTags(title: "かな", artist: "だれか", album: "アルバム", albumArtist: "みんな", track: "2", year: "2021")
        let song = try await download(video, tags, as: .m4a)
        #expect(names(in: "Music/みんな/アルバム") == ["02 かな.m4a"])
        let info = try #require(await SongInfo.read(from: song))
        #expect(info.tags == tags)
        #expect(abs((info.duration ?? 0) - 2) < 0.1)
        #expect(info.format.hasPrefix("AAC"))

        // 同じ名前の曲は、勝手に置き換えない
        await #expect(throws: FileProblem.self) { try await self.download(video, tags, as: .m4a) }

        tags.album = ""
        tags.albumArtist = ""
        let mp3 = try await download(video, tags, as: .mp3At192)
        #expect(names(in: "Music/だれか") == ["02 かな.mp3"])
        let mp3Info = try #require(await SongInfo.read(from: mp3))
        #expect(mp3Info.tags.title == "かな")
        #expect(mp3Info.tags.albumArtist == "だれか")
        #expect(mp3Info.tags.track == "2")
        #expect(mp3Info.tags.year == "2021")
        #expect(mp3Info.format.hasPrefix("MP3・192 kbps"))
    }

    @concurrent @Test(arguments: [SongFormat.m4a, .mp3At320])
    func ジャケットを付け_AACは変換しない(format: SongFormat) async throws {
        try await ToolRun.run(
            tools.ffmpeg, ["-i", "tone.wav", "-c:a", "aac_at", "-b:a", "128k", "-f", "ipod", "tone.m4a"], in: server.folder
        )
        try server.add(TestServer.picture, as: "cover.png")
        // YouTube と同じように、いくつかの音声から選べる動画
        let video = try #require(VideoInfo(json: Data("""
            {"id": "a", "title": "Song", "extractor": "youtube", "extractor_key": "Youtube",
             "webpage_url": "\(server.address)/watch", "thumbnails": [{"url": "\(server.address)/cover.png"}],
             "formats": [
                {"format_id": "139", "url": "\(server.address)/none.m4a", "ext": "m4a", "acodec": "mp4a.40.5", "vcodec": "none", "abr": 48},
                {"format_id": "140", "url": "\(server.address)/tone.m4a", "ext": "m4a", "acodec": "mp4a.40.2", "vcodec": "none", "abr": 128}
             ]}
            """.utf8)))
        let song = try await download(video, SongTags(title: "Song", artist: "A", album: "B"), as: format)
        #expect(names(in: "Music/A/B") == ["cover.jpg", "Song.\(format.fileExtension)"])

        let cover = try Data(contentsOf: song.deletingLastPathComponent().appending(component: "cover.jpg"))
        #expect(await SongInfo.read(from: song)?.artwork == cover)
        // ベースライン形式の JPEG には SOF0、プログレッシブ形式には SOF2 が入る
        #expect(cover.range(of: Data([0xFF, 0xC0, 0x00, 0x11])) != nil)
        #expect(cover.range(of: Data([0xFF, 0xC2, 0x00, 0x11])) == nil)
        if format == .m4a {
            // 中身は元と同じ。曲の終わりより後ろにある、再生されない部分だけは省かれる
            let source = try sound(in: server.folder.appending(component: "tone.m4a"))
            let copy = try sound(in: song)
            #expect(source.starts(with: copy))
            #expect(source.count - copy.count < 1_000)
        }
    }

    @concurrent @Test func 取り込めないリンクは_理由が分かる() async throws {
        let (videos, problems) = try await read("\(server.address)/missing.mp3")
        #expect(videos.isEmpty)
        #expect(problems.map(\.reason) == ["見つかりません。削除されたか、公開されていません。"])
        #expect(try await read("https://open.spotify.com/track/a").problems.map(\.reason) == ["Spotify からは、音を取り込めません。"])
    }

    @concurrent @Test func 検索で見つけた動画は_調べてからダウンロードする() async throws {
        let video = try #require(VideoInfo(json: Data("""
            {"_type": "url", "ie_key": "Generic", "id": "a", "url": "\(server.address)/tone.wav", "title": "曲"}
            """.utf8)))
        try await download(video, SongTags(title: "曲", artist: "だれか"), as: .m4a)
        #expect(names(in: "Music/だれか") == ["曲.m4a"])
    }

    @concurrent @Test func 途中で失敗したら_何も残さない() async throws {
        try server.add(Data("音声ではない".utf8), as: "broken.mp3")
        let video = try #require(try await read("\(server.address)/broken.mp3").videos.first)
        let problem = await #expect(throws: FileProblem.self) {
            try await self.download(video, SongTags(title: "a", artist: "b"), as: .m4a)
        }
        #expect(problem?.reason.hasPrefix("音声を変換できませんでした。") == true)
        #expect(names(in: "Music").isEmpty)
    }

    // MARK: - 道具

    private func read(_ link: String) async throws -> (videos: [VideoInfo], problems: [FileProblem]) {
        let (found, continuation) = AsyncStream.makeStream(of: VideoInfo.self)
        let problems = try await LinkReader.read(try #require(URL(string: link)), with: tools, found: continuation)
        return (await found.reduce(into: []) { $0.append($1) }, problems)
    }

    @discardableResult
    private func download(_ video: VideoInfo, _ tags: SongTags, as format: SongFormat) async throws -> URL {
        let download = SongDownload(video: video, tags: tags, format: format, library: library)
        let (updates, continuation) = AsyncStream.makeStream(of: Double?.self)
        _ = try await download.run(
            with: tools, lyricsSearch: LyricsSearch(server: #require(URL(string: server.address))), replacingExisting: false,
            progress: continuation
        )
        let progress = await updates.reduce(into: []) { $0.append($1) }
        #expect(progress.contains(1) && progress.last == .some(nil))
        return download.destination
    }

    private func names(in path: String) -> [String] {
        (try? FileItem.contents(of: library.root.appending(path: path)).map(\.name)) ?? []
    }

    /// MP4 の中の、音声の部分（`mdat`）。
    private func sound(in file: URL) throws -> Data {
        let data = try Data(contentsOf: file)
        let name = try #require(data.range(of: Data("mdat".utf8)))
        // 名前の前に、大きさと名前の8バイトを含めた長さが書いてある
        let size = data[(name.lowerBound - 4)..<name.lowerBound].reduce(0) { $0 << 8 | Int($1) }
        return data[name.upperBound...].prefix(size - 8)
    }
}
