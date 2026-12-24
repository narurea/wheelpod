import Foundation

nonisolated extension FileProblem {
    /// yt-dlp のエラー出力から、取り込めなかったものとその理由を取り出す。
    static func all(inYTDLPLog log: String) -> [FileProblem] {
        let problems = log.matches(of: /(?m)^ERROR: (?:\[[^\]]+\] (?:([\w-]+): )?)?(.+)$/).map { match in
            FileProblem(name: match.1.map { String($0) } ?? "", reason: explanation(ofYTDLPError: String(match.2)))
        }
        guard problems.isEmpty else { return problems }
        let lastLine = log.split(whereSeparator: \.isNewline).last.map { String($0) }
        return [FileProblem(name: "", reason: "yt-dlp が途中で止まりました。\(lastLine ?? "")")]
    }

    /// よくあるエラーは、何が起きたのかと、できることを日本語で説明する。
    private static func explanation(ofYTDLPError message: String) -> String {
        let explanations: [(words: [String], explanation: String)] = [
            (["Private video"], "非公開の動画です。"),
            (["confirm your age", "age-restricted"], "年齢の確認が必要な動画は、取り込めません。"),
            (["not a bot", "rate-limited", "HTTP Error 429"],
             "アクセスを一時的に断られました。時間をおいて、もう一度試してください。"),
            (["members-only", "Join this channel", "Premium members"], "会員限定の動画です。"),
            (["your country", "geo restriction", "geo-restricted"], "この地域では見られない動画です。"),
            (["Premieres in", "live event will begin", "waiting room"], "まだ公開されていない動画です。"),
            (["Video unavailable", "has been removed", "no longer available", "been terminated", "HTTP Error 404",
              "does not exist"],
             "見つかりません。削除されたか、公開されていません。"),
            (["Unsupported URL", "is not a valid URL"], "このリンクには対応していません。"),
            (["DRM"], "コピーが制限されているため、取り込めません。"),
            (["getaddrinfo", "nodename nor servname", "Failed to resolve", "timed out", "Network is unreachable",
              "Connection refused", "Connection reset"],
             "インターネットにつながりませんでした。"),
            (["HTTP Error 403", "Requested format is not available", "No video formats found", "Only images are available",
              "Unable to extract"],
             "サイトの変更に、yt-dlp が追い付いていない可能性があります。"
                 + "「設定」で yt-dlp を更新して、もう一度試してください。"),
        ]
        let known = explanations.first { $0.words.contains { message.localizedCaseInsensitiveContains($0) } }
        return known?.explanation ?? message
    }
}
