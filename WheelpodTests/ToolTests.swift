import Foundation
import Testing

nonisolated struct ToolTests {
    private let shell = URL(filePath: "/bin/sh")

    @concurrent @Test func 出力を1行ずつ受け取る() async throws {
        var lines: [String] = []
        try await ToolRun.run(shell, ["-c", "printf 'あ\\n\\n'; echo two; printf last"], in: .temporaryDirectory) { line in
            lines.append(String(decoding: line, as: UTF8.self))
        }
        #expect(lines == ["あ", "", "two", "last"])
    }

    @concurrent @Test func 長い出力とエラー出力が同時にあっても止まらない() async throws {
        var count = 0
        // どちらも、パイプにたまる量より多く出す
        let script = "i=0; while [ $i -lt 3000 ]; do printf '%0200d\\n' $i; printf '%0200d\\n' $i >&2; i=$((i+1)); done"
        try await ToolRun.run(shell, ["-c", script], in: .temporaryDirectory) { line in
            if line.count == 200 { count += 1 }
        }
        #expect(count == 3000)
    }

    @concurrent @Test func エラーで終わると_エラー出力が分かる() async throws {
        let failure = await #expect(throws: ToolRun.Failure.self) {
            try await ToolRun.run(shell, ["-c", "echo だめ >&2; exit 3"], in: .temporaryDirectory)
        }
        #expect(failure?.log == "だめ\n")
    }

    @concurrent @Test(.timeLimit(.minutes(1))) func 何度動かしても_止まらず_開いたままのファイルも残らない() async throws {
        let before = openFileCount
        try await withThrowingTaskGroup { group in
            for _ in 0..<8 {
                group.addTask {
                    for _ in 0..<100 {
                        try await ToolRun.run(URL(filePath: "/usr/bin/true"), [], in: .temporaryDirectory)
                    }
                }
            }
            try await group.waitForAll()
        }
        // 同時に動いているほかのテストの分は、増減することがある
        #expect(openFileCount - before < 200)
    }

    /// このプロセスが開いているファイルの数。
    private var openFileCount: Int {
        (0..<getdtablesize()).count { fcntl($0, F_GETFD) != -1 }
    }

    @Test func ないツールは_エラーになる() async {
        await #expect(throws: (any Error).self) {
            try await ToolRun.run(URL(filePath: "/nonexistent/tool"), [], in: .temporaryDirectory)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func 取り消すと_ツールも止まる() async throws {
        let (lines, continuation) = AsyncStream.makeStream(of: String.self)
        let task = Task {
            try await ToolRun.run(shell, ["-c", "echo $$; exec sleep 600"], in: .temporaryDirectory) { line in
                continuation.yield(String(decoding: line, as: UTF8.self))
            }
        }
        var iterator = lines.makeAsyncIterator()
        let line = await iterator.next()
        let processID = try #require(line.flatMap { pid_t($0) })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(kill(processID, 0) == -1)
    }

    @Test(.timeLimit(.minutes(1)))
    func 始める前に取り消されていても_止まる() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await ToolRun.run(shell, ["-c", "exec sleep 600"], in: .temporaryDirectory)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func ダウンロードしたものの印を外す() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inner = folder.appending(components: "yt-dlp", "_internal")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let files = [folder.appending(component: "ffmpeg"), inner.appending(component: ".hidden")]
        let mark = "com.apple.quarantine"
        for file in files {
            try Data("a".utf8).write(to: file)
            let value = "0083;00000000;Safari;"
            #expect(setxattr(file.path, mark, value, value.utf8.count, 0, 0) == 0)
        }
        #expect(files.allSatisfy { getxattr($0.path, mark, nil, 0, 0, 0) > 0 })

        Toolbox.removeDownloadMarks(in: folder)

        #expect(files.allSatisfy { getxattr($0.path, mark, nil, 0, 0, 0) == -1 })
    }

    @Test(arguments: [
        ("2026.12.12", "2026.12.30", true),
        ("2026.09.30", "2026.12.12", true),
        ("2026.12.12", "2026.12.12", false),
        ("2027.01.05", "2026.12.12", false),
        ("2026.12.12", "2026.12.12.1", true),
    ])
    func 番号で新しい版が分かる(version: String, other: String, isOlder: Bool) {
        #expect(Toolbox.isVersion(version, olderThan: other) == isOlder)
    }

    @Test func ytdlpのエラーから理由が分かる() {
        let log = """
            ERROR: [youtube] abc-_123: Private video. Sign in if you've been granted access to this video
            WARNING: something else
            ERROR: [youtube] def: Video unavailable. The uploader has not made this video available in your country
            ERROR: [generic] 'x' is not a valid URL
            ERROR: [youtube:tab] PLx: Something new: happened

            """
        let problems = FileProblem.all(inYTDLPLog: log)
        #expect(problems.map(\.name) == ["abc-_123", "def", "", "PLx"])
        #expect(problems.map(\.reason) == [
            "非公開の動画です。", "この地域では見られない動画です。", "このリンクには対応していません。", "Something new: happened",
        ])
        #expect(FileProblem.all(inYTDLPLog: "Traceback\nOSError: no\n").map(\.reason) == ["yt-dlp が途中で止まりました。OSError: no"])
        #expect(FileProblem.all(inYTDLPLog: "").count == 1)
    }
}
