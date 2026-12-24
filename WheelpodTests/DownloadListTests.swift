import Foundation
import Testing

/// 同時に動くほかのテストと、選んだ形式などが混ざらないようにする。
func defaults(for folder: URL) throws -> UserDefaults {
    try #require(UserDefaults(suiteName: folder.lastPathComponent))
}

/// 一覧に加えてからダウンロードが終わるまでの流れを、本物のツールで確かめる。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(2)))
final class DownloadListTests {
    private let folder: URL
    private let library: Library
    private let downloads: DownloadList
    private let server: TestServer
    private let copying = WorkQueue()

    init() throws {
        folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
        let tools = Toolbox(bundled: try #require(testTools), updates: folder.appending(component: "Updates"))
        library = Library(folder: folder.appending(component: "Library"), work: copying, player: Player())
        server = try TestServer(folder: folder.appending(component: "Site"), deno: tools.deno)
        let lyrics = LyricsSearch(server: try #require(URL(string: server.address)))
        downloads = DownloadList(library: library, tools: { tools }, lyricsSearch: lyrics, defaults: try defaults(for: folder))
        for name in ["one.wav", "two.wav"] { try server.add(TestServer.tone, as: name) }
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func リンクを加えてダウンロードし_iPodにコピーする() async throws {
        let item = try #require(try await add("one.wav").first)
        #expect(downloads.selection == [item.id])
        item.tags = SongTags(title: " かな ", artist: "だれか", album: "アルバム")
        try FileManager.default.createDirectory(at: server.folder.appending(component: "api"), withIntermediateDirectories: true)
        try server.add(Data(#"[{"trackName": "かな", "artistName": "だれか", "plainLyrics": "歌詞"}]"#.utf8), as: "api/search")
        try await download([item])
        let song = try #require(item.finished?.destination)
        #expect(song.lastPathComponent == "かな.m4a")
        #expect(downloads.queue.reports.map(\.title) == ["1 曲をダウンロードしました"])
        #expect(item.hasLyrics)

        let iPod = Place(kind: .device, root: folder.appending(component: "iPod"))
        try FileManager.default.createDirectory(at: iPod.root, withIntermediateDirectories: true)
        try Data("画像".utf8).write(to: song.deletingLastPathComponent().appending(component: "cover.jpg"))
        downloads.copy([item], to: FileBrowser(place: iPod, work: copying, player: Player()))
        try await wait { !self.copying.isBusy }
        let copied = try FileItem.contents(of: iPod.musicFolder.appending(path: "だれか/アルバム"))
        #expect(Set(copied.map(\.name)) == ["かな.m4a", "かな.txt", "cover.jpg"])
    }

    @Test func 動画としてダウンロードすると_題名だけを使う() async throws {
        try server.add(TestServer.clip, as: "clip.mp4")
        let item = try #require(try await add("clip.mp4").first)
        item.tags = SongTags(title: "曲名", artist: "だれか")
        item.videoTitle = " 題名 "
        downloads.format = .mp4
        try await download([item])
        #expect(item.finished?.destination == library.browser.place.videoFolder.appending(component: "題名.mp4"))
        #expect(downloads.queue.reports.map(\.title) == ["1 本の動画をダウンロードしました"])
        #expect(item.tags.artist == "だれか")
    }

    @Test func 同じリンクは重ねず_済んだ曲だけ入れ替える() async throws {
        let first = try #require(try await add("one.wav").first)
        first.tags.artist = "直した名前"
        #expect(try await add("one.wav").map(\.tags.artist) == ["直した名前"])

        try await download([first])
        #expect(first.finished != nil)
        let items = try await add("one.wav")
        #expect(items.count == 1)
        #expect(items.first !== first)
        #expect(items.first?.canStart == true)
    }

    @Test func 同じ名前になる曲は_後の曲を失敗にする() async throws {
        let items = try await add("one.wav", "two.wav")
        #expect(items.count == 2)
        for item in items { item.tags = SongTags(title: "同じ", artist: "だれか") }
        try await download(items)
        #expect(items.filter { $0.finished != nil }.count == 1)
        #expect(items.filter(\.canStart).count == 1)
        let report = try #require(downloads.queue.reports.first)
        #expect(report.title == "1 曲をダウンロードできませんでした")
        #expect(report.problems.map(\.reason) == ["ライブラリに、同じ名前の曲があります。"])
    }

    @Test func 中止すると_残りは始める前に戻る() async throws {
        let items = try await add("endless.mp3", "one.wav")
        downloads.start(items.sorted { first, _ in first.video?.title == "endless" })
        try await wait { items.contains { if case .downloading = $0.state { true } else { false } } }
        // ダウンロードしている間は、一覧から消せない
        downloads.remove(items)
        #expect(downloads.items.count == 2)

        downloads.queue.cancelCurrent()
        try await wait { !self.downloads.queue.isBusy }
        #expect(items.allSatisfy { $0.canStart })
        #expect(downloads.queue.reports.map(\.title) == ["ダウンロードを中止しました"])
        #expect(try FileItem.contents(of: library.browser.place.musicFolder).isEmpty)
    }

    @Test func 調べている途中でやめられる() async throws {
        downloads.add([1, 2, 3, 4].compactMap { URL(string: "\(server.address)/endless\($0)") })
        #expect(downloads.lookups.count == 4)
        for lookup in downloads.lookups { downloads.cancel(lookup) }
        try await wait { self.downloads.lookups.isEmpty }
        #expect(downloads.items.isEmpty)
        #expect(downloads.queue.reports.isEmpty)
    }

    @Test func 文章の中のリンクを見つける() {
        let links = DownloadList.links(in: "アイドル https://youtu.be/a?si=b\nhttp://example.com/c ftp://example.com/d ただの文")
        #expect(links.map(\.absoluteString) == ["https://youtu.be/a?si=b", "http://example.com/c"])
        #expect(DownloadList.links(in: "").isEmpty)
    }

    // MARK: - 道具

    private func add(_ names: String...) async throws -> [DownloadItem] {
        downloads.add(names.compactMap { URL(string: "\(server.address)/\($0)") })
        try await wait { self.downloads.lookups.isEmpty }
        return downloads.items
    }

    private func download(_ items: [DownloadItem]) async throws {
        downloads.start(items)
        try await wait {
            items.allSatisfy { if case .done = $0.state { true } else if case .failed = $0.state { true } else { false } }
                && !self.downloads.queue.isBusy
        }
    }

    private func wait(until condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }
}
