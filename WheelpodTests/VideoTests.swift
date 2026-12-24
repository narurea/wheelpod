import Foundation
import Testing

/// 動画を iPod 用に変換してコピーするところを、本物の ffmpeg で確かめる。
@Suite(.enabled(if: testTools != nil), .serialized, .timeLimit(.minutes(2)))
nonisolated final class VideoTests: Sendable {
    private let folder: URL
    private let library: Place
    private let device: Place
    private let ffmpeg: URL

    init() throws {
        folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
        library = Place(kind: .library, root: folder.appending(component: "Library"))
        device = Place(kind: .device, root: folder.appending(component: "iPod"))
        ffmpeg = Toolbox(bundled: try #require(testTools), updates: folder).ffmpeg
        for place in [library, device] {
            try FileManager.default.createDirectory(at: place.videoFolder, withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @concurrent @Test func iPodには変換して入れ_二回目は何もしない() async throws {
        let video = try add(TestServer.clip, as: "動画.mp4")
        let (result, progress) = try await copy([video], from: library, to: device)
        #expect(result.problems.isEmpty)
        #expect(result.copiedVideoCount == 1)
        #expect(names(in: device) == ["動画.mpg"])

        // 横長の動画は 320×180 になり、60 fps は半分になる
        let copied = device.videoFolder.appending(component: "動画.mpg")
        #expect(try header(of: copied) == Header(width: 320, height: 180, frameRate: 5))
        #expect(progress.contains { $0.conversion != nil })
        #expect(progress.map(\.copiedBytes) == progress.map(\.copiedBytes).sorted())
        #expect((progress.last?.fraction ?? 0) > 0.999)

        let again = try await copy([video], from: library, to: device).result
        #expect(again.copiedCount == 0)
        #expect(again.unchangedCount == 1)

        // Mac に元の動画があるので、iPod から戻しても増えない
        let back = try await copy([copied], from: device, to: library).result
        #expect(back.copiedCount == 0)
        #expect(names(in: library) == ["動画.mp4"])
    }

    @concurrent @Test(arguments: [
        // 縦長
        (["-vf", "scale=90:160,setsar=1"], Header(width: 136, height: 240, frameRate: 5)),
        // 4:3 で、24 fps
        (["-vf", "scale=640:480,setsar=1,fps=24"], Header(width: 320, height: 240, frameRate: 2)),
        // 画素が正方形ではなく、16:9 で表示する。25 fps を2倍にしたもの
        (["-vf", "scale=720:480,setsar=32/27,fps=50"], Header(width: 320, height: 180, frameRate: 3)),
        // 音がない
        (["-an"], Header(width: 320, height: 180, frameRate: 5)),
    ])
    fileprivate func 画面に収まる大きさと_標準のコマ数にする(options: [String], expected: Header) async throws {
        let clip = folder.appending(component: "clip.mp4")
        try TestServer.clip.write(to: clip)
        let video = library.videoFolder.appending(component: "a.mov")
        try await ToolRun.run(
            ffmpeg, ["-i", clip.path] + options + ["-c:v", "mpeg2video", "-c:a", "copy", "-f", "mp4", video.path], in: folder
        )
        let result = try await copy([video], from: library, to: device).result
        #expect(result.problems.isEmpty)
        #expect(try header(of: device.videoFolder.appending(component: "a.mpg")) == expected)
    }

    @concurrent @Test func 変換できない動画は飛ばし_ほかはコピーする() async throws {
        let videos = [
            try add(Data("動画ではない".utf8), as: "a.mp4"), try add(TestServer.clip, as: "b.mp4"),
            try add(Data("そのまま".utf8), as: "c.mpg"),
        ]
        let result = try await copy(videos, from: library, to: device).result
        #expect(result.problems.map(\.name) == ["a.mp4"])
        #expect(result.problems.first?.reason.hasPrefix("iPod 用に変換できませんでした。") == true)
        #expect(names(in: device) == ["b.mpg", "c.mpg"])
        #expect(try Data(contentsOf: device.videoFolder.appending(component: "c.mpg")) == Data("そのまま".utf8))
    }

    @MainActor @Test func 置き場所を決めずに加えると_曲と動画を分ける() async throws {
        let song = folder.appending(component: "a.mp3")
        let video = folder.appending(component: "b.MP4")
        try TestServer.tone.write(to: song)
        try TestServer.clip.write(to: video)
        let work = WorkQueue()
        let browser = FileBrowser(place: device, work: work, player: Player())
        browser.tools = { [folder] in Toolbox(bundled: testTools!, updates: folder) }
        browser.add([song, video])
        while work.reports.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(work.reports.first?.problems.isEmpty == true)
        #expect(names(in: device) == ["b.mpg"])
        #expect(try FileItem.contents(of: device.musicFolder).map(\.name) == ["a.mp3"])
        #expect(browser.defaultFolder(for: [video])?.item.name == "Videos")
        #expect(browser.defaultFolder(for: [song, video]) == nil)
    }

    @concurrent @Test func 同じ名前になる動画は_1つだけコピーする() async throws {
        let videos = [try add(TestServer.clip, as: "a.mp4"), try add(TestServer.clip, as: "a.mov")]
        let result = try await copy(videos, from: library, to: device).result
        #expect(result.copiedCount == 1)
        #expect(result.problems.count == 1)
    }

    @concurrent @Test func 途中でやめると_何も残さない() async throws {
        let video = try add(TestServer.clip, as: "a.mp4")
        let plan = try await plan([video], from: library, to: device)
        let task = Task { [ffmpeg] in
            await plan.run(
                replacingConflicts: false, ffmpeg: ffmpeg, progress: AsyncStream.makeStream(of: CopyProgress.self).continuation
            )
        }
        task.cancel()
        let result = await task.value
        #expect(result.copiedCount == 0)
        #expect(result.problems.isEmpty)
        #expect(names(in: device).isEmpty)
    }

    @concurrent @Test func 長さから_変換したあとの大きさを見積もる() async throws {
        let video = try add(TestServer.clip, as: "a.mp4")
        #expect(try await VideoConversion.measuring(video, with: ffmpeg).duration == 0.5)
        // 1分で、およそ 9 MB
        #expect((8_500_000...9_500_000).contains(VideoConversion(duration: 60).estimatedSize))
        #expect(try await VideoConversion.measuring(add(Data(), as: "b.mp4"), with: ffmpeg).duration == nil)
    }

    // MARK: - 道具

    /// MPEG の映像の先頭にある情報。
    fileprivate struct Header: Equatable, Sendable {
        let width: Int
        let height: Int
        /// 2 が 24、3 が 25、5 が 30 fps。
        let frameRate: Int
    }

    private func header(of file: URL) throws -> Header {
        let data = try Data(contentsOf: file)
        let start = try #require(data.range(of: Data([0, 0, 1, 0xB3]))).upperBound
        let bytes = data[start...].prefix(4).map { Int($0) }
        return Header(width: bytes[0] << 4 | bytes[1] >> 4, height: (bytes[1] & 15) << 8 | bytes[2], frameRate: bytes[3] & 15)
    }

    private func add(_ data: Data, as name: String) throws -> URL {
        let file = library.videoFolder.appending(component: name)
        try data.write(to: file)
        return file
    }

    private func names(in place: Place) -> [String] {
        (try? FileItem.contents(of: place.videoFolder).map(\.name)) ?? []
    }

    private func plan(_ videos: [URL], from source: Place, to destination: Place) async throws -> CopyPlan {
        try await CopyPlan(copying: CopySource.mirroring(videos, from: source, to: destination), to: destination)
            .measuringVideos(with: ffmpeg)
    }

    private func copy(
        _ videos: [URL], from source: Place, to destination: Place
    ) async throws -> (result: CopyResult, progress: [CopyProgress]) {
        let (updates, continuation) = AsyncStream.makeStream(of: CopyProgress.self)
        let result = try await plan(videos, from: source, to: destination)
            .run(replacingConflicts: false, ffmpeg: ffmpeg, progress: continuation)
        return (result, await updates.reduce(into: []) { $0.append($1) })
    }
}
