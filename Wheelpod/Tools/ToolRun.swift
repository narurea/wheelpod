import Foundation

/// 同梱したツールの実行。
nonisolated enum ToolRun {
    /// ツールがエラーで終わった。
    struct Failure: LocalizedError {
        /// エラー出力の中身。
        let log: String

        /// エラー出力の最後の行。理由は、たいていここに出る。
        var lastLine: String { log.split(whereSeparator: \.isNewline).last.map { String($0) } ?? "" }
        var errorDescription: String? { lastLine }
    }

    /// ツールを最後まで動かす。標準出力は、出るたびに1行ずつ `onLine` に渡す。
    ///
    /// タスクが取り消されたら、ツールを止めて `CancellationError` を投げる。
    @concurrent
    static func run(
        _ tool: URL, _ arguments: [String], in folder: URL, environment: [String: String] = [:],
        onLine: (Data) -> Void = { _ in }
    ) async throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let errors = Pipe()
        process.standardError = errors
        // waitUntilExit() で待つと、まれに、終わったことに気付かずに止まったままになる
        let (ending, continuation) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in continuation.finish() }

        // terminate() の SIGTERM は、このアプリのスレッドの設定を引き継いだツールには届かないことがある
        @Sendable func stop() {
            let id = process.processIdentifier
            // 動き出す前の 0 に送ると、このアプリも止まってしまう
            if process.isRunning, id > 0 { kill(id, SIGKILL) }
        }

        try await withTaskCancellationHandler {
            try process.run()
            // 取り消されても、ツールが止まるまでは待つように、取り消しの及ばないタスクで待つ
            let exited = Task { for await _ in ending {} }
            // 動き出す前に取り消されていると、onCancel では止められていない
            if Task.isCancelled { stop() }
            async let log = lines(from: errors.fileHandleForReading).reduce(into: Data()) { log, line in
                log += line + "\n".utf8
            }
            for await line in lines(from: output.fileHandleForReading) {
                onLine(line)
            }
            let message = String(decoding: await log, as: UTF8.self)
            await exited.value
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { throw Failure(log: message) }
        } onCancel: {
            stop()
        }
    }

    private static func lines(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            // 出力を待つ間はスレッドが止まるので、専用のスレッドを使う
            Thread.detachNewThread {
                var rest = Data()
                while case let chunk = handle.availableData, !chunk.isEmpty {
                    var pieces = chunk.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
                    let last = pieces.removeLast()
                    for piece in pieces {
                        continuation.yield(rest + piece)
                        rest = Data()
                    }
                    rest += last
                }
                if !rest.isEmpty { continuation.yield(rest) }
                continuation.finish()
            }
        }
    }
}
