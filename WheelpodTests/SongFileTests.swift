import Foundation
import Testing

struct SongChangesTests {
    @Test func 直したところだけを変える() {
        let tags = SongTags(title: "曲", artist: "だれか", album: "アルバム", albumArtist: "だれか", track: "1", year: "2021")
        #expect(tags.editable.albumArtist == "")
        #expect(SongChanges(from: tags, to: tags.editable).isEmpty)

        // アルバムアーティストは、別の名前にしていなければ、アーティストと一緒に変わる
        var edited = tags.editable
        edited.artist = " 別の人 "
        edited.year = ""
        #expect(SongChanges(from: tags, to: edited).texts == [.artist: "別の人", .albumArtist: "別の人", .year: ""])

        var compilation = tags
        compilation.albumArtist = "Various Artists"
        edited = compilation.editable
        edited.artist = "別の人"
        #expect(SongChanges(from: compilation, to: edited).texts == [.artist: "別の人"])

        // 元からなければ、書き足さない
        edited = SongTags(title: "曲")
        edited.artist = "別の人"
        #expect(SongChanges(from: SongTags(title: "曲"), to: edited).texts == [.artist: "別の人"])
    }
}

struct SongEditorTests {
    @Test func 何曲かあるときは_入力した欄だけを変える() {
        func info(_ tags: SongTags, artwork: Data) -> SongInfo { SongInfo(tags: tags, format: "", embeddedArtwork: artwork) }
        let songs = [
            SongTags(title: "一", artist: "A ", album: "X", albumArtist: "A ", year: "2020"),
            SongTags(title: "二", artist: "B", album: "X", albumArtist: "V", year: "2021"),
        ]
        let common = CommonInfo(info(songs[0], artwork: Data([1]))).combined(with: info(songs[1], artwork: Data([2])))
        #expect(common.songCount == 2)
        #expect(common.tags == SongTags(album: "X"))
        #expect(common.texts[.artist] == nil && !common.hasSameArtwork && common.artwork == nil)
        #expect(common.edit(to: common.tags, artwork: nil).isEmpty)

        var edited = common.tags
        edited.year = "2024"
        #expect(common.edit(to: edited, artwork: nil).changes(from: songs[0]).texts == [.year: "2024"])

        // 共通の値は、空にすると消える。値の違う欄は、空のままなら変えない
        edited.album = ""
        #expect(common.edit(to: edited, artwork: nil).texts == [.year: "2024", .album: ""])

        // アルバムアーティストは、アーティストと同じだった曲だけ、一緒に変わる
        let artist = SongEdit(texts: [.artist: "C"])
        #expect(artist.changes(from: songs[0]).texts == [.artist: "C", .albumArtist: "C"])
        #expect(artist.changes(from: songs[1]).texts == [.artist: "C"])
        #expect(artist.changes(from: SongTags(artist: "C")).isEmpty)
    }

    @Test func トラック番号は_数字だけになる() {
        #expect(SongEditor.trackNumber(from: "３") == "3")
        #expect(SongEditor.trackNumber(from: "3/12") == "3/12")
        #expect(SongEditor.trackNumber(from: "A面 4") == "4")
    }

    @Test func 選んだ画像は_正方形のJPEGにする() throws {
        #expect(try #require(Artwork.squareJPEG(fromPhoto: TestServer.picture)).starts(with: [0xFF, 0xD8]))
        #expect(Artwork.squareJPEG(fromPhoto: Data("画像ではない".utf8)) == nil)
    }
}

struct ID3TagTests {
    @Test func 変えない項目は_そのまま残る() throws {
        let lyrics = Data([1]) + Data("jpn".utf8) + [0xFF, 0xFE, 0, 0, 0xFF, 0xFE, 0x42, 0x30]
        let file = tag(3, frames: [frame("TIT2", Data([0]) + Data("old".utf8)), frame("USLT", lyrics), frame("TYER", Data([0]) + Data("2001".utf8))])
        var id3 = try ID3Tag(in: file + Data([0xFF, 0xFB]))
        #expect(id3.length == file.count)
        id3.apply(SongChanges(texts: [.title: "新しい名前", .year: ""], artwork: Data([0xFF, 0xD8, 0xFF, 0x00])))

        let saved = try ID3Tag(in: try id3.data)
        #expect(saved.version == 3)
        #expect(saved.frames.map(\.id) == ["USLT", "TIT2", "APIC"])
        #expect(saved.frames[0].body == lyrics)
        #expect(saved.frames[1].body.starts(with: [1, 0xFF, 0xFE, 0xB0, 0x65]))
        #expect(saved.frames[2].body.suffix(4) == Data([0xFF, 0xD8, 0xFF, 0x00]))
    }

    @Test func 古い版や_書き方の違うものも読める() throws {
        // 2.2 は、項目の名前と長さが3バイトずつ
        let picture = Data([0]) + Data("PNG".utf8) + [3, 0, 1, 2]
        let old = tag(2, frames: [
            Data("TT2".utf8) + [0, 0, 4, 0] + Data("old".utf8), Data("PIC".utf8) + [0, 0, UInt8(picture.count)] + picture,
        ])
        let upgraded = try ID3Tag(in: old)
        #expect(upgraded.version == 3)
        #expect(upgraded.frames.map(\.id) == ["TIT2", "APIC"])
        #expect(upgraded.frames[1].body == Data([0]) + Data("image/png".utf8) + [0, 3, 0, 1, 2])

        // FF のあとに 00 を足してあるもの
        let spaced = tag(3, flags: 0x80, frames: [frame("PRIV", Data([0xFF, 0x00, 0xE0]))])
        #expect(try ID3Tag(in: Data(spaced.dropLast(10 + 3)) + [0x50, 0x52, 0x49, 0x56, 0, 0, 0, 2, 0, 0, 0xFF, 0x00, 0xE0]).frames[0].body == Data([0xFF, 0xE0]))

        // 昔の iTunes が書いた 2.4 は、長さの書き方が決まりと違う
        let long = Data([3]) + Data(repeating: 0x61, count: 200)
        let iTunes = tag(4, frames: [frame("TIT2", long), frame("TPE1", Data([3, 0x62]))])
        #expect(try ID3Tag(in: iTunes).frames.map(\.body.count) == [201, 2])
    }

    @Test func 壊れているものは_書き換えない() {
        let file = tag(3, frames: [frame("TIT2", Data([0, 0x61]))])
        #expect(throws: ID3Tag.Unreadable.self) { try ID3Tag(in: file.dropLast(1)) }
        #expect(throws: ID3Tag.Unreadable.self) { try ID3Tag(in: tag(3, frames: [Data("TIT2".utf8) + [0, 0, 9, 0, 0, 0, 0]])) }
        #expect(throws: ID3Tag.Unreadable.self) { try ID3Tag(in: tag(3, frames: [Data("abc!".utf8) + Data(count: 6)])) }
    }

    private func tag(_ version: UInt8, flags: UInt8 = 0, frames: [Data]) -> Data {
        let body = frames.reduce(Data(), +)
        return Data("ID3".utf8) + [version, 0, flags, 0, 0, UInt8(body.count >> 7), UInt8(body.count & 0x7F)] + body
    }

    private func frame(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + Data(bigEndian: UInt32(body.count)) + [0, 0] + body
    }
}

/// 本物の曲を作って、情報を書き換える。`testVolume` がなければ、ふつうのフォルダを iPod の代わりにする。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(1)))
nonisolated final class SongFileTests: Sendable {
    private let folder: URL
    private let ffmpeg: URL

    init() throws {
        folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
        ffmpeg = try #require(testTools).appending(component: "ffmpeg")
        for place in ["Library/Music", "iPod/Music"] {
            try FileManager.default.createDirectory(at: folder.appending(path: place), withIntermediateDirectories: true)
        }
        try TestServer.tone.write(to: folder.appending(component: "tone.wav"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @concurrent @Test(arguments: ["m4a", "mp3"], [Place.Kind.library, .device])
    func 音はそのままで_情報だけが変わる(format: String, kind: Place.Kind) async throws {
        let cover = try picture(), newCover = try picture()
        #expect(cover == newCover)
        let place = Place(kind: kind, root: folder.appending(component: kind == .library ? "Library" : "iPod"))
        let song = place.musicFolder.appending(component: "曲.\(format)")
        try cover.write(to: folder.appending(component: "cover.jpg"))
        try await makeSong(song, ["title=古い名前", "artist=だれか", "album=アルバム", "album_artist=だれか", "track=2", "date=2021", "genre=Pop"])
        try cover.write(to: place.musicFolder.appending(component: "cover.jpg"))
        let sound = try await sound(in: song)
        let old = try #require(await SongInfo.read(from: song))
        #expect(old.embeddedArtwork == cover)

        // ジャケットだけは、中身の違うものにする
        let artwork = cover + Data([0])
        var tags = old.tags.editable
        tags.title = "とても長い新しい名前"
        tags.artist = "別の人"
        try await SongFile.apply(CommonInfo(old).edit(to: tags, artwork: artwork), to: try #require(FileItem(url: song)), in: place)

        let new = try #require(await SongInfo.read(from: song))
        #expect(new.tags == SongTags(title: "とても長い新しい名前", artist: "別の人", album: "アルバム", albumArtist: "別の人", track: "2", year: "2021"))
        #expect(new.genre == old.genre)
        #expect(new.embeddedArtwork == artwork)
        #expect(try await self.sound(in: song) == sound)
        #expect(try Data(contentsOf: place.musicFolder.appending(component: "cover.jpg")) == artwork)

        // 項目を消す。もう一度書き換えても、音は変わらない
        try await SongFile.apply(SongEdit(texts: [.album: "", .track: "3"]), to: try #require(FileItem(url: song)), in: place)
        let last = try #require(await SongInfo.read(from: song))
        #expect(last.tags == SongTags(title: "とても長い新しい名前", artist: "別の人", albumArtist: "別の人", track: "3", year: "2021"))
        #expect(last.embeddedArtwork == artwork)
        #expect(try await self.sound(in: song) == sound)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.root.path) == ["Music"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.musicFolder.path).sorted() == ["cover.jpg", "曲.\(format)"].sorted())
    }

    @concurrent @Test func 情報のない曲にも_付けられる() async throws {
        let place = Place(kind: .device, root: folder.appending(component: "iPod"))
        for format in ["m4a", "mp3"] {
            let song = place.musicFolder.appending(component: "a.\(format)")
            try await makeSong(song, [])
            let sound = try await sound(in: song)
            try await SongFile.apply(SongEdit(texts: [.title: "名前", .year: "1999"]), to: try #require(FileItem(url: song)), in: place)
            #expect(try #require(await SongInfo.read(from: song)).tags == SongTags(title: "名前", year: "1999"))
            #expect(try await self.sound(in: song) == sound)
        }
    }

    @concurrent @Test func 書き換えられないときは_元の曲が残る() async throws {
        let place = Place(kind: .device, root: folder.appending(component: "iPod"))
        let broken = place.musicFolder.appending(component: "a.mp3")
        try Data("曲ではない".utf8).write(to: broken)
        await #expect(throws: FileProblem.self) {
            try await SongFile.apply(SongEdit(texts: [.title: "a"]), to: try #require(FileItem(url: broken)), in: place)
        }
        #expect(try Data(contentsOf: broken) == Data("曲ではない".utf8))

        let song = place.musicFolder.appending(component: "b.m4a")
        try await makeSong(song, ["title=a"])
        let before = try Data(contentsOf: song)
        let problem = await #expect(throws: FileProblem.self) {
            try await SongFile.apply(SongEdit(texts: [.track: "A面"]), to: try #require(FileItem(url: song)), in: place)
        }
        #expect(problem?.reason == "トラック番号には、数字を入れてください。")
        #expect(try Data(contentsOf: song) == before)
    }

    @concurrent @Test func 何曲かを_まとめて変える() async throws {
        let place = Place(kind: .device, root: folder.appending(component: "iPod"))
        try await makeSong(place.musicFolder.appending(component: "1.mp3"), ["title=一", "artist=A", "album=X", "track=1"])
        try await makeSong(place.musicFolder.appending(component: "2.m4a"), ["title=二", "artist=B", "album=Y", "album_artist=V", "track=2"])
        try Data("曲ではない".utf8).write(to: place.musicFolder.appending(component: "3.mp3"))
        let root = try #require(FileItem(url: place.musicFolder))
        let songs = await SongFile.editableSongs(in: [root])
        #expect(songs.map(\.name) == ["1.mp3", "2.m4a", "3.mp3"])

        let work = await WorkQueue()
        let browser = await FileBrowser(place: place, work: work, player: Player())
        await browser.edit(songs, SongEdit(texts: [.artist: "C", .album: "Z"]))
        while await work.isBusy { try await Task.sleep(for: .milliseconds(20)) }
        let first = try #require(await SongInfo.read(from: songs[0].url)), second = try #require(await SongInfo.read(from: songs[1].url))
        #expect(first.tags == SongTags(title: "一", artist: "C", album: "Z", track: "1"))
        #expect(second.tags == SongTags(title: "二", artist: "C", album: "Z", albumArtist: "V", track: "2"))
        let report = try #require(await work.reports.first)
        #expect(await report.title == "2 曲の情報を変えました")
        #expect(await report.problems.map(\.name) == ["3.mp3"])

        // 同じ内容なら、ファイルに触らない
        let date = FileItem(url: songs[0].url)?.modified
        #expect(try await !SongFile.apply(SongEdit(texts: [.artist: "C"]), to: songs[0], in: place))
        #expect(FileItem(url: songs[0].url)?.modified == date)
    }

    // MARK: - 道具

    /// 2秒の曲を作る。「cover.jpg」があれば、ジャケットにする。
    private func makeSong(_ song: URL, _ metadata: [String]) async throws {
        let isM4A = song.pathExtension == "m4a"
        let hasCover = FileItem(url: folder.appending(component: "cover.jpg")) != nil
        var arguments = ["-v", "error", "-i", "tone.wav"]
        if hasCover { arguments += ["-i", "cover.jpg", "-map", "0:a", "-map", "1:v", "-c:v", "copy", "-disposition:v:0", "attached_pic"] }
        arguments += isM4A
            ? ["-c:a", "aac_at", "-movflags", "+faststart", "-f", "ipod"] : ["-c:a", "libmp3lame", "-id3v2_version", "3", "-f", "mp3"]
        try await ToolRun.run(ffmpeg, arguments + metadata.flatMap { ["-metadata", $0] } + [song.path], in: folder)
    }

    /// ffmpeg で取り出した、音の部分。音の場所が書き換えでずれると、違うものになる。
    private func sound(in song: URL) async throws -> Data {
        let format = song.pathExtension == "m4a" ? ["ipod", "-map_metadata", "-1"] : ["mp3", "-id3v2_version", "0", "-write_xing", "0"]
        let output = folder.appending(component: "sound")
        try? FileManager.default.removeItem(at: output)
        try await ToolRun.run(ffmpeg, ["-v", "error", "-i", song.path, "-map", "0:a", "-c", "copy", "-f"] + format + [output.path], in: folder)
        return try Data(contentsOf: output)
    }

    private func picture() throws -> Data {
        let file = folder.appending(component: "picture.png")
        try TestServer.picture.write(to: file)
        return try #require(Artwork.squareJPEG(from: file))
    }
}
