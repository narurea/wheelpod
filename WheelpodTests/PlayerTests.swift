import Foundation
import Testing

@Suite(.serialized, .timeLimit(.minutes(1)))
final class PlayerTests {
    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
    private let place: Place

    init() {
        place = Place(kind: .library, root: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - 順番

    @Test func 一覧の順に_隣のフォルダへ進む() async throws {
        // 名前は、番号の大きさの順に並ぶ。フォルダは、ファイルより先に並ぶ
        let songs = ["Music/A/Album/2 b.mp3", "Music/A/Album/10 a.m4a", "Music/B/c.flac", "Music/z.mp3", "last.wav"]
        for path in songs + ["Music/A/Album/cover.jpg", "Music/A/空/メモ.txt", "Music/B/.隠れた曲.mp3"] { try write(path) }

        #expect(await SongOrder.firstSong(in: folder)?.url.path == file(songs[0]).path)
        for (first, second) in zip(songs, songs.dropFirst()) {
            #expect(await SongOrder.song(nextTo: file(first), in: place, forward: true)?.url.path == file(second).path)
            #expect(await SongOrder.song(nextTo: file(second), in: place, forward: false)?.url.path == file(first).path)
        }
        #expect(await SongOrder.song(nextTo: file(songs[0]), in: place, forward: false) == nil)
        #expect(await SongOrder.song(nextTo: file("last.wav"), in: place, forward: true) == nil)

        // 流している間に、フォルダごとなくなっていても、続きへ進む
        try FileManager.default.removeItem(at: file("Music/A"))
        #expect(await SongOrder.song(nextTo: file(songs[0]), in: place, forward: true)?.url.path == file(songs[2]).path)
    }

    // MARK: - 再生。音は出さない

    @Test func 終わったら次の曲に進み_最後の曲で止まる() async throws {
        let player = try makePlayer()
        try TestServer.tone.write(to: try write("Music/A/1.wav"))
        try TestServer.tone.write(to: try write("Music/B/2.wav"))
        player.play(try item("Music/A/1.wav"), in: place)
        #expect(player.isPlaying)
        try await wait { player.info != nil && player.time > 0 }
        #expect(player.info?.duration == 2)

        try await wait { player.song?.name == "2.wav" }
        #expect(player.isPlaying)
        try await wait { !player.isPlaying }
        #expect(player.song?.name == "2.wav")
        #expect(player.problem == nil)
        try await wait { player.time == 0 }
    }

    @Test func 一時停止と_位置と_前後の曲() async throws {
        let player = try makePlayer()
        for name in ["1", "2", "3"] { try TestServer.tone.write(to: try write("Music/\(name).wav")) }
        player.play(try item("Music/1.wav"), in: place)
        try await wait { player.time > 0 }
        player.toggle()
        #expect(!player.isPlaying)
        player.seek(to: 1.5)
        #expect(player.time == 1.5)
        try await Task.sleep(for: .seconds(1))
        #expect(abs(player.time - 1.5) < 0.1)

        // 続けて押すと、押した数だけ進む。止まっていれば、止まったまま
        player.next()
        player.next()
        try await wait { player.song?.name == "3.wav" }
        #expect(!player.isPlaying)
        player.previous()
        try await wait { player.song?.name == "2.wav" }

        // 選び直したら、前に押した「次の曲」では進まない
        player.next()
        player.play(try item("Music/1.wav"), in: place)
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.song?.name == "1.wav")

        player.stop(playing: [file("Musi")])
        #expect(player.song != nil)
        player.stop(playing: [file("Music")])
        #expect(player.song == nil)
        #expect(!player.isPlaying)
    }

    @Test func 再生できない曲では_理由を出す() async throws {
        let player = try makePlayer()
        try write("Music/a.mp3")
        player.play(try item("Music/a.mp3"), in: place)
        try await wait { player.problem != nil }
        #expect(!player.isPlaying)
    }

    // MARK: - 道具

    private func makePlayer() throws -> Player {
        let player = Player(defaults: try #require(UserDefaults(suiteName: "WheelpodTests")))
        player.volume = 0
        return player
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(condition())
    }

    private func file(_ path: String) -> URL {
        folder.appending(path: path)
    }

    private func item(_ path: String) throws -> FileItem {
        try #require(FileItem(url: file(path)))
    }

    @discardableResult
    private func write(_ path: String) throws -> URL {
        let url = file(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("曲".utf8).write(to: url)
        return url
    }
}
