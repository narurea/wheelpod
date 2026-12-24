import Foundation
import Testing

/// 確認の画面を出さない操作だけを試す。
@Suite(.serialized, .timeLimit(.minutes(1)))
final class PlaylistTests {
    private let folder: URL
    private let library: Place
    private let work = WorkQueue()
    private let player = Player()
    private let browser: FileBrowser
    private let playlists: PlaylistLibrary

    private var device: Place { browser.place }

    init() throws {
        folder = (testVolume ?? URL.temporaryDirectory).appending(component: "WheelpodTests-\(UUID().uuidString)")
        library = Place(kind: .library, root: folder.appending(component: "Library"))
        browser = FileBrowser(place: Place(kind: .device, root: folder.appending(component: "iPod")), work: work, player: player)
        playlists = PlaylistLibrary(browser: browser, work: work, player: player)
        browser.onMove = { [weak playlists] in playlists?.update(moved: $0) }
        for path in ["iPod/Music/A/1 朝.mp3", "iPod/Music/A/2 夜.m4a", "iPod/Music/A/cover.jpg", "iPod/Music/B/3.opus"] {
            try write("曲", to: path)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - ファイルの読み書き

    @Test func Rockboxやほかのアプリが書いたものを読める() async throws {
        let text = "\u{FEFF}#EXTM3U\r\n#EXTINF:3,朝\r\n/Music/A/1 朝.mp3  \r\n../Music/B/./3.opus\n"
            + "C:\\Music\\A\\2 夜.m4a\n\n/Music/ない曲.mp3\n../../../Music/A/1 朝.mp3\n"
        try write(text, to: "iPod/Playlists/通学用.m3u8")
        try Data([0x2F, 0x4D, 0x75, 0x73, 0x69, 0x63, 0x2F, 0x41, 0x2F, 0x31, 0x20, 0x92, 0xA9, 0x2E, 0x6D, 0x70, 0x33])
            .write(to: folder.appending(path: "iPod/Playlists/古い.m3u"))
        try write("x", to: "iPod/Playlists/.隠れたもの.m3u8")

        await load()
        #expect(playlists.playlists.map(\.name) == ["古い", "通学用"])
        #expect(playlists.playlists[0].entries.map(\.isMissing) == [false])
        let songs = playlists.playlists[1].entries
        #expect(songs.map { device.components(of: $0.file)!.joined(separator: "/") } == [
            "Music/A/1 朝.mp3", "Music/B/3.opus", "Music/A/2 夜.m4a", "Music/ない曲.mp3", "Music/A/1 朝.mp3",
        ])
        #expect(songs.map(\.isMissing) == [false, false, false, true, false])

        // 書き直しても、注釈は曲と一緒に残る
        playlists.move([0], to: 2, in: playlists.playlists[1].id)
        await playlists.finish()
        #expect(try read("通学用.m3u8") == """
            ../Music/B/3.opus
            #EXTM3U
            #EXTINF:3,朝
            ../Music/A/1 朝.mp3
            ../Music/A/2 夜.m4a
            ../Music/ない曲.mp3
            ../Music/A/1 朝.mp3

            """)
    }

    @Test func 作る_足す_並べ替える_外す_名前を変える() async throws {
        await load()
        #expect(playlists.playlists.isEmpty)
        let id = try #require(await playlists.create(named: "..夜/ドライブ. "))
        #expect(playlists.shown?.name == "夜／ドライブ")

        // フォルダは、曲だけを一覧の順に足す
        playlists.add([url("iPod/Music/A"), url("iPod/Music/B/3.opus")], from: device, to: id)
        try await wait { self.names == ["1 朝.mp3", "2 夜.m4a", "3.opus"] }
        #expect(work.reports.first?.title == "「夜／ドライブ」に 3 曲を追加しました")
        playlists.move([2], to: 0, in: id)
        playlists.selection = Set(playlists.shown?.entries.suffix(2).map(\.id) ?? [])
        playlists.remove([try #require(playlists.shown?.entries[1].id)], from: id)
        #expect(playlists.selection.count == 1)
        await playlists.finish()
        #expect(try read("夜／ドライブ.m3u8") == "../Music/B/3.opus\n../Music/A/2 夜.m4a\n")
        #expect(FileManager.default.fileExists(atPath: url("iPod/Music/A/1 朝.mp3").path))

        // 編集のすぐあとに名前を変えても、編集が残る
        playlists.add([url("iPod/Music/A/1 朝.mp3")], from: device, to: id, before: playlists.shown?.entries[1].id)
        try await wait { self.names.count == 3 }
        await playlists.rename(id, to: "朝")
        #expect(try files("iPod/Playlists") == ["朝.m3u8"])
        #expect(try read("朝.m3u8") == "../Music/B/3.opus\n../Music/A/1 朝.mp3\n../Music/A/2 夜.m4a\n")

        // 読み直しても、選んだものが変わらない
        let entries = playlists.shown?.entries.map(\.id)
        playlists.refresh()
        playlists.remove([], from: id)
        await playlists.finish()
        #expect(playlists.shownID == id)
        #expect(playlists.shown?.entries.map(\.id) == entries)
        // 途中のファイルが残らない
        #expect(try files("iPod") == ["Music", "Playlists"])
    }

    @Test func Macの曲は_iPodにコピーしてから足す() async throws {
        try write("曲", to: "Library/Music/C/4?.mp3")
        try write("絵", to: "Library/Music/C/cover.jpg")
        try write("曲", to: "Finder/5.mp3")
        let id = try #require(await playlists.create(named: "新しい"))
        playlists.add([url("Library/Music/C")], from: library, to: id)
        playlists.add([url("Finder/5.mp3")], from: nil, to: id)
        // もうコピーしてあるものも足せる
        playlists.add([url("Library/Music/C/4?.mp3")], from: library, to: id)
        try await wait { !self.work.isBusy }
        await playlists.finish()
        #expect(work.reports.map(\.title) == ["「新しい」に 1 曲を追加しました"])
        #expect(try read("新しい.m3u8") == "../Music/C/4？.mp3\n../Music/5.mp3\n../Music/C/4？.mp3\n")
        #expect(FileManager.default.fileExists(atPath: url("iPod/Music/C/cover.jpg").path))
    }

    @Test func iPodの中で曲を移すと_プレイリストも直る() async throws {
        try write("/music/a/1 朝.mp3\n/Music/B/3.opus\n/Music/A2/x.mp3\n", to: "iPod/Playlists/x.m3u8")
        await load()
        await browser.refresh()
        let music = try #require(browser.root.children?.first { $0.item.name == "Music" })
        await browser.load(music)
        let album = try #require(music.children?.first { $0.item.name == "A" })
        browser.rename(album, to: "名前")
        try await wait { self.names.first == "1 朝.mp3" && self.path(0) == "Music/名前/1 朝.mp3" }
        browser.move([url("iPod/Music/B/3.opus")], into: album)
        try await wait { self.path(1) == "Music/名前/3.opus" }
        await playlists.finish()
        #expect(try read("x.m3u8") == "../Music/名前/1 朝.mp3\n../Music/名前/3.opus\n../Music/A2/x.mp3\n")
    }

    @Test func プレイリストの順に進む() async throws {
        try write("/Music/A/2 夜.m4a\n/Music/B/3.opus\n/Music/ない.mp3\n/Music/A/1 朝.mp3\n/Music/A/2 夜.m4a\n", to: "iPod/Playlists/x.m3u8")
        await load()
        let list = try #require(playlists.shown)
        playlists.play(list.id)
        try await wait { self.player.song?.name == "2 夜.m4a" }
        // Mac で再生できない形式と、見つからない曲は飛ばす
        player.next()
        try await wait { self.player.song?.name == "1 朝.mp3" }
        // 流している曲を外しても、続きに進む
        playlists.remove([list.entries[3].id], from: list.id)
        player.next()
        try await wait { self.player.song?.name == "2 夜.m4a" }
        player.previous()
        try await Task.sleep(for: .milliseconds(200))
        #expect(player.song?.name == "2 夜.m4a")
        player.stop()
    }

    @Test func 相対パスでは長すぎる曲は_いちばん上からの場所を書く() async throws {
        let folders = String(repeating: "あ", count: 60) + "/"
        try write("\u{FEFF}/\(folders)\(String(repeating: "x", count: 60)).mp3\n/\(folders)\(String(repeating: "x", count: 61)).mp3\n", to: "iPod/Playlists/x.m3u8")
        await load()
        playlists.remove([], from: try #require(playlists.shownID))
        await playlists.finish()
        #expect(try read("x.m3u8").split(separator: "\n").map { $0.prefix(3) } == ["../", "/ああ"])
    }

    @Test func 同じ名前や_長すぎる名前では作れない() async throws {
        try write("", to: "iPod/Playlists/x.m3u8")
        for name in ["x", String(repeating: "あ", count: 90)] {
            await #expect(throws: (any Error).self) { try await Playlist.create(named: name, in: self.device) }
        }
        #expect(try files("iPod/Playlists") == ["x.m3u8"])
    }

    // MARK: - 道具

    private var names: [String] { playlists.shown?.entries.map { FileItem.name(of: $0.file) } ?? [] }

    private func path(_ index: Int) -> String? {
        playlists.shown.flatMap { device.components(of: $0.entries[index].file)?.joined(separator: "/") }
    }

    private func load() async {
        playlists.refresh()
        await playlists.finish()
    }

    private func url(_ path: String) -> URL { folder.appending(path: path) }

    private func write(_ text: String, to path: String) throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(path))
    }

    /// 先頭の印を除いた中身。
    private func read(_ name: String) throws -> String {
        let data = try Data(contentsOf: url("iPod/Playlists/\(name)"))
        #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
        return String(decoding: data.dropFirst(3), as: UTF8.self)
    }

    private func files(_ path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url(path).path)
            .map(\.precomposedStringWithCanonicalMapping).filter { !$0.hasPrefix(".fseventsd") }.sorted()
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }
}
