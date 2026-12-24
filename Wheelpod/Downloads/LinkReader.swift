import Foundation

/// リンクの先に、どんな曲があるかを調べる。
nonisolated enum LinkReader {
    /// 見つけるたびに `found` に渡し、取り込めないものは最後にまとめて返す。
    @concurrent
    static func read(
        _ link: URL, with tools: Toolbox, found: AsyncStream<VideoInfo>.Continuation
    ) async throws -> [FileProblem] {
        defer { found.finish() }
        guard link.host()?.contains("spotify") != true else {
            return [FileProblem(name: link.absoluteString, reason: "Spotify のリンクには、まだ対応していません。")]
        }
        var problems: [FileProblem] = []
        let arguments = [
            "--dump-json", "--ignore-errors", "--format", "ba/b",
            // 自動翻訳の字幕の一覧は、とても長いうえに使わない
            "--extractor-args", "youtube:skip=translated_subs",
            "--", link.absoluteString,
        ]
        do {
            try await tools.runYTDLP(arguments, in: .temporaryDirectory) { line in
                guard let video = VideoInfo(json: line) else { return }
                if video.isLive {
                    problems.append(FileProblem(name: video.title, reason: "配信中の動画は、取り込めません。"))
                } else {
                    found.yield(video)
                }
            }
        } catch let failure as ToolRun.Failure {
            problems += FileProblem.all(inYTDLPLog: failure.log)
        }
        return problems
    }
}
