import Foundation
import System
import Testing

/// iPod の代わりに使う、FAT32 の使い捨てのボリューム。環境変数 `WHEELPOD_TEST_VOLUME` で渡す。
nonisolated let testVolume = ProcessInfo.processInfo.environment["WHEELPOD_TEST_VOLUME"]
    .map { URL(filePath: $0, directoryHint: .isDirectory) }

/// 実際のフォルダに書き込んで確かめる。`testVolume` がなければ、ふつうのフォルダを iPod の代わりにする。
@Suite(.serialized)
final class CopyTests {
    private let folder: URL
    private let library: Place
    private let device: Place

    init() throws {
        let name = "WheelpodTests-\(UUID().uuidString)"
        folder = URL.temporaryDirectory.appending(component: name)
        library = Place(kind: .library, root: folder.appending(component: "Library"))
        device = Place(kind: .device, root: (testVolume ?? folder).appending(component: name))
        try library.prepare()
        try device.makeFolder(at: device.root)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: device.root)
    }

    @Test func 同じ階層にコピーされ_余分なファイルが残らない() async throws {
        try write("one", to: library, "Music/Artist/Album/01 が.mp3")
        try write("two", to: library, "Music/Artist/Album/02.mp3")
        let result = try await copy(["Music/Artist"], from: library, to: device)

        #expect(result.copiedCount == 2)
        #expect(result.problems.isEmpty)
        #expect(try read(device, "Music/Artist/Album/01 が.mp3") == "one")
        #expect(try read(device, "Music/Artist/Album/02.mp3") == "two")
        #expect(try allNames(in: device) == ["Music", "Artist", "Album", "01 が.mp3", "02.mp3"])
    }

    @Test func 二回目は同じファイルをコピーしない() async throws {
        try write("one", to: library, "Music/a.mp3")
        _ = try await copy(["Music/a.mp3"], from: library, to: device)
        let result = try await copy(["Music/a.mp3"], from: library, to: device)
        #expect(result.copiedCount == 0)
        #expect(result.unchangedCount == 1)
    }

    @Test func 中身の違うファイルは_選んだときだけ置き換える() async throws {
        try write("new content", to: library, "Music/a.mp3")
        try write("old", to: device, "Music/a.mp3")

        var plan = try plan(["Music/a.mp3"], from: library, to: device)
        #expect(plan.conflicts.count == 1)
        var result = await run(plan, replacing: false)
        #expect(result.keptCount == 1)
        #expect(try read(device, "Music/a.mp3") == "old")

        plan = try self.plan(["Music/a.mp3"], from: library, to: device)
        result = await run(plan, replacing: true)
        #expect(result.copiedCount == 1)
        #expect(try read(device, "Music/a.mp3") == "new content")
    }

    @Test func 置き換えるときの空き容量は_増える分と1つ分で足りる() throws {
        for name in ["a", "b", "c"] {
            try write(String(repeating: "n", count: 1000), to: library, "Music/\(name).mp3")
            try write(String(repeating: "o", count: 900), to: device, "Music/\(name).mp3")
        }
        try write("new", to: library, "Music/d.mp3")
        let plan = try plan(["Music"], from: library, to: device)
        #expect(plan.neededBytes(for: plan.newFiles) == 3 + 32_768)
        #expect(plan.neededBytes(for: plan.conflicts) == 1000 + 32_768 + 100 * 2)
    }

    @Test(.enabled(if: testVolume != nil))
    func 空き容量が足りなければ_書き込む前に止める() async throws {
        try write("", to: library, "Music/big.mp3")
        let handle = try FileHandle(forWritingTo: library.root.appending(path: "Music/big.mp3"))
        try handle.truncate(atOffset: 2_000_000_000)
        try handle.close()
        let result = try await copy(["Music"], from: library, to: device)
        #expect(result.interruption != nil)
        #expect(result.copiedCount == 0)
        #expect(try allNames(in: device).isEmpty)
    }

    @Test func iPodで使えない名前は直してコピーする() async throws {
        try write("x", to: library, "Music/AC:DC/Who? What.../01 a|b.mp3")
        let result = try await copy(["Music/AC:DC"], from: library, to: device)
        #expect(result.copiedCount == 1)
        #expect(try allNames(in: device) == ["Music", "AC／DC", "Who？ What", "01 a｜b.mp3"])
    }

    @Test func 長すぎるパスはコピーせずに知らせる() async throws {
        let artist = String(repeating: "あ", count: 50)
        let title = String(repeating: "い", count: 40)
        try write("x", to: library, "Music/\(artist)/\(title).mp3")
        try write("x", to: library, "Music/\(artist)/short.mp3")
        let result = try await copy(["Music/\(artist)"], from: library, to: device)
        #expect(result.copiedCount == 1)
        #expect(result.problems.map(\.name) == ["\(title).mp3"])
    }

    @Test func 直した名前が重なるときは_上書きせずに知らせる() async throws {
        try write("1", to: library, "Music/a?.mp3")
        try write("2", to: library, "Music/a？.mp3")
        let result = try await copy(["Music"], from: library, to: device)
        #expect(result.copiedCount == 1)
        #expect(result.problems.count == 1)
    }

    @Test func 途中でやめると_書きかけのファイルが残らない() async throws {
        try write("one", to: library, "Music/a.mp3")
        let plan = try plan(["Music/a.mp3"], from: library, to: device)
        // 書き込むファイルを作ったあと、中身を書き込む前に止まる
        let task = Task { await run(plan, replacing: false) }
        task.cancel()
        let result = await task.value
        #expect(result.interruption == .cancelled)
        #expect(result.copiedCount == 0)
        #expect(try allNames(in: device) == ["Music"])
    }

    @Test func 前回の書きかけは_次のコピーで片付く() async throws {
        try write("partial", to: device, ".wheelpod-tmp/file")
        try write("one", to: library, "Music/a.mp3")
        _ = try await copy(["Music/a.mp3"], from: library, to: device)
        #expect(try allNames(in: device) == ["Music", "a.mp3"])
    }

    @Test func フォルダを自分の中にはコピーしない() throws {
        try write("one", to: library, "Music/a.mp3")
        let source = CopySource(url: library.root, folder: library.musicFolder)
        let plan = try CopyPlan(copying: [source], to: library)
        #expect(plan.newFiles.isEmpty)
        #expect(plan.problems.count == 1)
    }

    @Test func 空のフォルダもコピーする() async throws {
        try FileManager.default.createDirectory(at: url(library, "Music/Empty"), withIntermediateDirectories: true)
        let result = try await copy(["Music/Empty"], from: library, to: device)
        #expect(result.problems.isEmpty)
        #expect(try allNames(in: device) == ["Music", "Empty"])
    }

    @Test func 名前を変えても拡張子は残る() async throws {
        try write("one", to: device, "Music/a.mp3")
        let item = try #require(FileItem(url: url(device, "Music/a.mp3")))
        let renamed = try await FileOperations.rename(item, to: "A", in: device)
        #expect(renamed.name == "A.mp3")
        #expect(try allNames(in: device) == ["Music", "A.mp3"])
    }

    @Test func 移動先に同じ名前があれば_どちらも消さない() async throws {
        try write("1", to: device, "Music/a.mp3")
        try write("2", to: device, "Music/Album/a.mp3")
        let (_, problems) = await FileOperations.move([url(device, "Music/a.mp3")], into: url(device, "Music/Album"), of: device)
        #expect(problems.count == 1)
        #expect(try read(device, "Music/a.mp3") == "1")
        #expect(try read(device, "Music/Album/a.mp3") == "2")
    }

    @Test func フォルダごと移動できる() async throws {
        try write("1", to: device, "Music/Old/Album/a.mp3")
        try write("2", to: device, "Music/New/b.mp3")
        let (_, problems) = await FileOperations.move([url(device, "Music/Old/Album")], into: url(device, "Music/New"), of: device)
        #expect(problems.isEmpty)
        #expect(try read(device, "Music/New/Album/a.mp3") == "1")
    }

    @Test func iPodのフォルダを中身ごと削除できる() async throws {
        for number in 1...30 {
            try write("x", to: device, "Music/Album/\(number).mp3")
        }
        let item = try #require(FileItem(url: url(device, "Music/Album")))
        let problems = await FileOperations.delete([item], from: device)
        #expect(problems.isEmpty)
        #expect(try allNames(in: device) == ["Music"])
    }

    @Test func 新規フォルダの名前は重ならない() async throws {
        let first = try await FileOperations.createFolder(in: device.root, of: device)
        let second = try await FileOperations.createFolder(in: device.root, of: device)
        #expect(first.lastPathComponent == "新規フォルダ")
        #expect(second.lastPathComponent == "新規フォルダ 2")
        #expect(try allNames(in: device) == ["新規フォルダ", "新規フォルダ 2"])
    }

    // MARK: -

    private func url(_ place: Place, _ path: String) -> URL {
        path.split(separator: "/").reduce(place.root) { $0.appending(component: String($1)) }
    }

    private func write(_ text: String, to place: Place, _ path: String) throws {
        let url = url(place, path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        // FAT32 では、ここで書き込んだだけでも「._」のファイルができるので、消しておく
        if place == device { try find(in: place, "-name", "._*", "-delete") }
    }

    private func read(_ place: Place, _ path: String) throws -> String {
        try String(contentsOf: url(place, path), encoding: .utf8)
    }

    private func plan(_ paths: [String], from source: Place, to destination: Place) throws -> CopyPlan {
        try CopyPlan(copying: CopySource.mirroring(paths.map { url(source, $0) }, from: source, to: destination), to: destination)
    }

    private func run(_ plan: CopyPlan, replacing: Bool) async -> CopyResult {
        await plan.run(
            replacingConflicts: replacing, ffmpeg: Toolbox.current.ffmpeg, progress: AsyncStream.makeStream(of: CopyProgress.self).continuation
        )
    }

    private func copy(_ paths: [String], from source: Place, to destination: Place) async throws -> CopyResult {
        await run(try plan(paths, from: source, to: destination), replacing: false)
    }

    /// 隠しファイルも含めた、すべての名前。
    private func allNames(in place: Place) throws -> Set<String> {
        Set(try find(in: place).map { ($0 as NSString).lastPathComponent.precomposedStringWithCanonicalMapping })
    }

    /// `FileManager` の一覧には「._」のファイルが出ないので、find コマンドを使う。
    @discardableResult
    private func find(in place: Place, _ conditions: String...) throws -> [String] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/find")
        process.arguments = [place.root.path, "-mindepth", "1"] + conditions
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}
