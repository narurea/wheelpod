import Foundation

/// 曲の歌詞。
nonisolated struct Lyrics: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        /// 歌い始める時刻（秒）。時刻のない歌詞では `nil`。
        let time: Double?
        let text: String
    }

    /// 書いてあるとおりの文章。時刻なども含む。
    let text: String
    /// 画面に出す行。Rockbox と同じように、時刻のある歌詞では、時刻のない行を除いて、時刻の順に並べる。
    let lines: [Line]

    var isSynced: Bool { lines.first?.time != nil }

    /// - Returns: 何も書いていなければ `nil`。
    init?(_ text: String) {
        self.text = text.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !self.text.isEmpty else { return nil }
        let rows = self.text.split(separator: "\n", omittingEmptySubsequences: false)
        let synced = Self.syncedLines(in: rows)
        lines = synced.isEmpty ? rows.map { Line(time: nil, text: String($0)) } : synced
    }

    private static func syncedLines(in rows: [Substring]) -> [Line] {
        var lines: [Line] = []
        var offset = 0.0
        for var row in rows {
            if let match = row.wholeMatch(of: /\[offset:\s*([+-]?[0-9]+)\s*\]\s*/) {
                offset = (Double(match.1) ?? 0) / 1000
                continue
            }
            var times: [Double] = []
            // 同じ文を何度も歌うところは、時刻が続けて書いてあることがある
            while let match = row.prefixMatch(of: /\[([0-9]{1,2}):([0-9]{2})(?:[.:]([0-9]{2,3}))?\]/) {
                let fraction = match.3.flatMap { Double("0.\($0)") } ?? 0
                times.append((Double(match.1) ?? 0) * 60 + (Double(match.2) ?? 0) + fraction)
                row = row[match.range.upperBound...]
            }
            guard !times.isEmpty else { continue }
            // 単語ごとの時刻
            let text = row.replacing(/<[0-9]{1,2}:[0-9]{2}(?:[.:][0-9]{2,3})?>/, with: "").trimmingCharacters(in: .whitespaces)
            lines += times.map { Line(time: $0, text: text) }
        }
        return lines.map { Line(time: $0.time! + offset, text: $0.text) }.sorted { $0.time! < $1.time! }
    }

    /// `time` のときに歌っている行。歌い始める前は `nil`。
    func currentLine(at time: Double) -> Int? {
        lines.lastIndex { $0.time.map { $0 <= time } ?? false }
    }

    /// 時刻を除いたもの。
    var withoutTimes: Lyrics? {
        Lyrics(lines.map(\.text).joined(separator: "\n"))
    }
}
