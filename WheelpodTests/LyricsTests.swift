import SwiftUI
import Testing

struct LyricsTextTests {
    @Test func 時刻のある歌詞は_時刻の順に並べる() throws {
        let lyrics = try #require(Lyrics("""
            [ti:曲]\r\n[ar:だれか]\r\n[00:10.50]二行目 \r\n時刻のない行\r\n[00:01.5]読めない時刻
            [00:05.00][01:20.123]<00:05.00>くり<00:05.50>返し\r\n[00:12.00]\r\n
            """))
        #expect(lyrics.isSynced)
        #expect(lyrics.lines.map(\.time) == [5, 10.5, 12, 80.123])
        #expect(lyrics.lines.map(\.text) == ["くり返し", "二行目", "", "くり返し"])
        #expect(lyrics.currentLine(at: 4.9) == nil)
        #expect(lyrics.currentLine(at: 5) == 0)
        #expect(lyrics.currentLine(at: 79) == 2)
        #expect(lyrics.currentLine(at: 500) == 3)
        #expect(lyrics.withoutTimes?.text == "くり返し\n二行目\n\nくり返し")
        // Rockbox と同じように、正の数なら、そのぶん遅らせる
        #expect(Lyrics("[00:01.00]a\n[offset:+500]")?.lines.map(\.time) == [1.5])
    }

    @Test func 時刻のない歌詞は_そのまま出す() throws {
        let lyrics = try #require(Lyrics("\n一行目\n\n[サビ]\n二行目\n\n"))
        #expect(!lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == ["一行目", "", "[サビ]", "二行目"])
        #expect(lyrics.currentLine(at: 10) == nil)
        #expect(Lyrics(" \n\t") == nil)
    }
}

/// 確認の画面を出さない操作だけを試す。
@Suite(.serialized, .timeLimit(.minutes(1)))
final class LyricsFileTests {
    private let folder: URL
    private let library: Place
    private let device: Place

    init() throws {
        let name = "WheelpodTests-\(UUID().uuidString)"
        folder = URL.temporaryDirectory.appending(component: name)
        library = Place(kind: .library, root: folder.appending(component: "Library"))
        device = Place(kind: .device, root: (testVolume ?? folder).appending(component: name + "-iPod"))
        for place in [library, device] {
            try FileManager.default.createDirectory(at: place.musicFolder, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: device.root)
    }

    @Test func 形式に合わせて書き込み_古い形式を残さない() async throws {
        let song = try write("曲", to: device, "1. が.mp3")
        try await LyricsFile.save(Lyrics("ただの\n歌詞"), for: song, in: device)
        #expect(try names(in: device) == ["1. が.mp3", "1. が.txt"])
        #expect(try Data(contentsOf: device.musicFolder.appending(component: "1. が.txt")) == Data("\u{FEFF}ただの\n歌詞\n".utf8))

        try await LyricsFile.save(Lyrics("[00:01.00]歌詞"), for: song, in: device)
        #expect(try names(in: device) == ["1. が.lrc", "1. が.mp3"])
        #expect(await LyricsFile.read(for: song) == Lyrics("[00:01.00]歌詞"))

        try await LyricsFile.save(nil, for: song, in: device)
        #expect(try names(in: device) == ["1. が.mp3"])
        #expect(await LyricsFile.read(for: song) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: device.root.path).filter { $0.hasPrefix(".wheelpod") } == [])
    }

    @Test func ほかのアプリが書いた歌詞も読める() async throws {
        let song = try write("曲", to: library, "a.mp3")
        let file = library.musicFolder.appending(component: "a.lrc")
        for encoding in [String.Encoding.utf8, .shiftJIS, .utf16] {
            try #require("[00:01.00]夜の歌".data(using: encoding)).write(to: file)
            #expect(await LyricsFile.read(for: song)?.lines.map(\.text) == ["夜の歌"])
        }
        // 曲ではないものと同じ名前の文章は、歌詞ではない
        let picture = try write("絵", to: library, "a.jpg")
        #expect(LyricsFile.files(of: picture).isEmpty)
    }

    @Test func 名前や場所を変えると_歌詞もついていく() async throws {
        let song = try write("曲", to: device, "a.mp3")
        try write("歌詞", to: device, "a.txt")
        let renamed = try await FileOperations.rename(try #require(FileItem(url: song)), to: "朝", in: device)
        #expect(try names(in: device) == ["朝.mp3", "朝.txt"])

        let album = device.musicFolder.appending(component: "Album")
        try device.makeFolder(at: album)
        let lyrics = device.musicFolder.appending(component: "朝.txt")
        let (moved, problems) = await FileOperations.move([renamed.url, lyrics], into: album, of: device)
        #expect(moved.count == 1)
        #expect(problems.isEmpty)
        #expect(try names(in: device) == ["Album", "朝.mp3", "朝.txt"])
        #expect(try read(device, "Album/朝.txt") == "歌詞")
    }

    @Test func 移す先に別の歌詞があれば_何も変えない() async throws {
        let song = try write("曲", to: device, "a.mp3")
        for name in ["a.lrc", "b.lrc"] { try write(name, to: device, name) }
        await #expect(throws: FileProblem.self) {
            try await FileOperations.rename(try #require(FileItem(url: song)), to: "b.mp3", in: self.device)
        }
        #expect(try names(in: device) == ["a.lrc", "a.mp3", "b.lrc"])
        #expect(try read(device, "b.lrc") == "b.lrc")
    }

    @Test func 曲を消すと_歌詞も消える() async throws {
        let songs = try ["a.mp3", "a.m4a", "b.mp3"].map { try write("曲", to: device, $0) }
        for name in ["a.lrc", "b.lrc", "b.txt", "c.txt"] { try write("歌詞", to: device, name) }
        // 同じ名前の曲が残っている間は、歌詞も残す
        #expect(await FileOperations.delete([try #require(FileItem(url: songs[0]))], from: device).isEmpty)
        #expect(try names(in: device) == ["a.lrc", "a.m4a", "b.lrc", "b.mp3", "b.txt", "c.txt"])
        let items = songs.dropFirst().map(\.lastPathComponent) + ["b.lrc"]
        let problems = await FileOperations.delete(
            try items.map { try #require(FileItem(url: device.musicFolder.appending(component: $0))) }, from: device
        )
        #expect(problems.isEmpty)
        #expect(try names(in: device) == ["c.txt"])
    }

    @Test func 曲をコピーすると_歌詞もコピーされる() async throws {
        let song = try write("曲", to: library, "a?.mp3")
        let lyrics = try write("時刻なし", to: library, "a?.txt")
        let other = try write("曲", to: library, "a?.m4a")
        try write("歌詞ではない", to: library, "b.txt")
        try write("古い", to: device, "a？.lrc")
        for sources in [[song], [lyrics, song, other]] {
            let plan = try CopyPlan(copying: CopySource.mirroring(sources, from: library, to: device), to: device)
            let (_, updates) = AsyncStream.makeStream(of: CopyProgress.self)
            let result = await plan.run(replacingConflicts: false, ffmpeg: Toolbox.current.ffmpeg, progress: updates)
            #expect(result.problems.isEmpty)
            #expect(result.interruption == nil)
        }
        #expect(try names(in: device) == ["a？.m4a", "a？.mp3", "a？.txt"])
        #expect(try read(device, "a？.txt") == "時刻なし")
    }

    @discardableResult
    private func write(_ text: String, to place: Place, _ path: String) throws -> URL {
        let url = place.musicFolder.appending(path: path)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func read(_ place: Place, _ path: String) throws -> String {
        String(decoding: try Data(contentsOf: place.musicFolder.appending(path: path)), as: UTF8.self)
    }

    /// Music の中の、すべての名前。
    private func names(in place: Place) throws -> [String] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: place.musicFolder.path)
        return paths.map { ($0 as NSString).lastPathComponent.precomposedStringWithCanonicalMapping }.sorted()
    }
}

struct LyricsMatchTests {
    @Test func 曲名の余分なところを除く() {
        #expect(LyricsSearch.mainTitle(of: "夜に駆ける (feat. だれか)") == "夜に駆ける")
        #expect(LyricsSearch.mainTitle(of: "Song feat. Someone") == "Song")
        #expect(LyricsSearch.mainTitle(of: "廻廻奇譚【Live】") == "廻廻奇譚")
        #expect(LyricsSearch.mainTitle(of: "secret base 〜君がくれたもの〜") == "secret base")
        #expect(LyricsSearch.mainTitle(of: "(I Can't Get No)") == "(I Can't Get No)")
        #expect(LyricsSearch.key("Ｄｏｎ’t  Stop!") == LyricsSearch.key("don't stop"))
        #expect(LyricsSearch.key("が") == LyricsSearch.key("か\u{3099}"))
    }
}

/// 手元のサーバーを、歌詞のサイトの代わりにする。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(1)))
final class LyricsSearchTests {
    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
    private let server: TestServer
    private let search: LyricsSearch
    private let tags = SongTags(title: "夜の歌 (Official)", artist: "だれか")

    init() throws {
        server = try TestServer(folder: folder.appending(component: "Site"), deno: #require(testTools).appending(component: "deno"))
        search = LyricsSearch(server: try #require(URL(string: server.address)))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func 長さの近いものから_時刻のある歌詞を選ぶ() async throws {
        try answer("""
            [{"trackName": "夜の歌", "artistName": "別の人", "duration": 200, "syncedLyrics": "[00:01.00]別の人"},
             {"trackName": "夜の歌", "artistName": "だれか, だれか2", "duration": 230, "syncedLyrics": "[00:01.00]長い", "plainLyrics": "長い"},
             {"trackName": "夜の歌 (Live)", "artistName": "ダレカ・だれか", "duration": 202, "syncedLyrics": null, "plainLyrics": "時刻なし"},
             {"trackName": "夜の歌", "artistName": "だれか", "duration": 203, "syncedLyrics": "[00:01.00]正しい", "plainLyrics": "正しい"}]
            """)
        #expect(try await search.find(tags, duration: 201)?.text == "[00:01.00]正しい")
        // 長さの合うものがなければ、時刻は使わない
        #expect(try await search.find(tags, duration: 240)?.text == "長い")
        #expect(try await search.find(tags, duration: nil)?.isSynced == false)
        #expect(try await search.find(SongTags(title: "昼の歌", artist: "だれか"), duration: 200) == nil)
        #expect(try await search.find(SongTags(title: "夜の歌"), duration: 200) == nil)
    }

    @Test func 日本語の曲では_ローマ字の歌詞を選ばない() async throws {
        try answer("""
            [{"trackName": "夜の歌", "artistName": "だれか", "duration": 200, "syncedLyrics": "[00:01.00]Yoru no uta"},
             {"trackName": "夜の歌", "artistName": "だれか", "duration": 200, "syncedLyrics": "[00:01.00]夜の歌\\n[00:01.00]Song of the night"},
             {"trackName": "夜の歌", "artistName": "だれか", "duration": 202, "syncedLyrics": "[00:01.00]夜の歌 yeah"}]
            """)
        #expect(try await search.find(tags, duration: 200)?.text == "[00:01.00]夜の歌 yeah")
    }

    @Test func アーティスト名がローマ字でも_間違えようがなければ使う() async throws {
        let romanized = #"{"trackName": "夜の歌", "artistName": "Dare Ka", "duration": 200, "syncedLyrics": "[00:01.00]夜の歌"}"#
        try answer("[\(romanized)]")
        #expect(try await search.find(tags, duration: 201)?.isSynced == true)
        #expect(try await search.find(tags, duration: 210) == nil)
        #expect(try await search.find(tags, duration: nil) == nil)
        #expect(try await search.find(SongTags(title: "夜の歌", artist: "Someone"), duration: 200) == nil)
        try answer(#"[\#(romanized), {"trackName": "夜の歌", "artistName": "Betsu No Hito", "duration": 300, "plainLyrics": "夜"}]"#)
        #expect(try await search.find(tags, duration: 200) == nil)
    }

    @Test func 歌のない曲や_つながらないとき() async throws {
        try answer(#"[{"trackName": "夜の歌", "artistName": "だれか", "duration": 200, "instrumental": true, "plainLyrics": ""}]"#)
        #expect(try await search.find(tags, duration: 200) == nil)
        try FileManager.default.removeItem(at: server.folder.appending(path: "api/search"))
        await #expect(throws: FileProblem.self) { try await self.search.find(self.tags, duration: 200) }
    }

    private func answer(_ json: String) throws {
        try FileManager.default.createDirectory(at: server.folder.appending(component: "api"), withIntermediateDirectories: true)
        try server.add(Data(json.utf8), as: "api/search")
    }
}
