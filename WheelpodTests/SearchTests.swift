import AppKit
import Testing

struct SearchWordTests {
    @Test(arguments: [
        ("yoasobi", "YOASOBI"), ("ＹＯＡＳＯＢＩ", "Yoasobi"), ("あいみょん", "アイミョン"), ("ｱｲﾐｮﾝ", "あいみょん"),
        ("beyonce", "Beyoncé"), ("ガ", "カ\u{3099}"), ("夜", "夜に駆ける"),
    ])
    func 書き方が違っても見つかる(query: String, name: String) {
        #expect(SongIndex.folded(name).contains(SongIndex.folded(query)))
    }

    @Test func 濁点の違いは区別する() {
        #expect(strstr(SongIndex.folded("ガラス"), SongIndex.folded("カラス")) == nil)
        #expect(strstr(SongIndex.folded("ガラス"), SongIndex.folded("カ")) == nil)
    }

    @Test func 言葉は空白で区切る() {
        #expect(SongIndex.words(in: " a　B  ") == ["a", "b"])
        #expect(SongIndex.words(in: "　") == [])
    }
}

/// 一覧の代わりに、見つかったものを出す。ウインドウは画面に出さない。
@Suite(.serialized, .timeLimit(.minutes(1)))
final class SearchTests {
    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
    private let work = WorkQueue()
    private let library: FileBrowser

    private var found: [String]? { library.results?.children?.map(\.item.name) }

    init() async throws {
        _ = NSApplication.shared
        library = FileBrowser(place: Place(kind: .library, root: folder), work: work, player: Player())
        for path in ["Music/米津玄師/STRAY SHEEP/01 Lemon.mp3", "Music/YOASOBI/01 夜に駆ける.mp3", "Music/YOASOBI/cover.jpg", "Videos/Lemon MV.mp4"] {
            try write(path)
        }
        await library.refresh()
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func ファイルとフォルダの名前から探す() async throws {
        await search("lemon")
        #expect(found == ["01 Lemon.mp3", "Lemon MV.mp4"])
        #expect(library.resultCount == 2)
        // 言葉を全部含むものだけ。フォルダの名前でも見つかり、画像などは出ない
        await search("LEMON 米津")
        #expect(found == ["01 Lemon.mp3"])
        await search("yoasobi")
        #expect(found == ["01 夜に駆ける.mp3"])
        // いちばん上のフォルダの名前では、全部は見つからない
        await search("music")
        #expect(found == [])
        await search(" ")
        #expect(found == nil)
        #expect(library.shownRoot === library.root)
    }

    @Test func 同じ名前の曲も_別々に出る() async throws {
        try write("Music/別の人/01 Lemon.mp3")
        await search("01 lemon")
        #expect(found == ["01 Lemon.mp3", "01 Lemon.mp3"])
        let nodes = try #require(library.results?.children)
        // 漢字の名前の並び順は、Mac の言語によって違う
        #expect(Set(nodes.map { library.location(of: $0.item) }) == ["別の人", "米津玄師/STRAY SHEEP"])

        // 読み込み直すと、なくなったものが消えて、残ったものは同じもののまま
        try FileManager.default.removeItem(at: nodes[0].item.url)
        await library.refresh()
        await finishSearch()
        #expect(library.results?.children?.count == 1)
        #expect(library.results?.children?.first === nodes[1])
    }

    @Test(.enabled(if: testTools != nil)) func 曲の情報から探す() async throws {
        try TestServer.tone.write(to: folder.appending(component: "tone.wav"))
        try await ToolRun.run(
            try #require(testTools).appending(component: "ffmpeg"),
            ["-v", "error", "-i", "tone.wav", "-metadata", "title=Pretender", "-metadata", "artist=Official髭男dism", "Music/a.mp3"],
            in: folder
        )
        await search("髭男 pretender")
        #expect(found == ["a.mp3"])
    }

    private func search(_ query: String) async {
        library.query = query
        await finishSearch()
    }

    private func finishSearch() async {
        while library.isSearching { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func write(_ path: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("曲".utf8).write(to: file)
    }
}
