import Foundation

/// M4A に入っている、曲名などの書き換え。
///
/// M4A は、長さと種類の付いた箱が入れ子になっている。曲名などは moov → udta → meta → ilst の中にある。
/// ほかの箱は、中身をそのまま残す。
nonisolated enum MP4Tags {
    struct Unreadable: Error {}

    private struct Box {
        let type: String
        var payload: Data

        var data: Data {
            get throws {
                guard let size = UInt32(exactly: payload.count + 8), let name = type.data(using: .isoLatin1) else { throw Unreadable() }
                return Data(bigEndian: size) + name + payload
            }
        }
    }

    /// 書き換えたファイルの中身。順につなげると、1つのファイルになる。
    static func applying(_ changes: SongChanges, to file: Data) throws -> [Data] {
        let ranges = try topLevelBoxes(in: file)
        // moof があるのは、配信用に細かく分けたファイル。音の場所が、いろいろなところに書いてある
        guard !ranges.contains(where: { $0.type == "moof" }),
              let old = ranges.first(where: { $0.type == "moov" }), old.headerLength == 8
        else { throw Unreadable() }

        let payload = Data(file[(old.range.lowerBound + 8)..<old.range.upperBound])
        var new = try updating("udta", in: payload, orCreating: Data()) { udta in
            try updating("meta", in: udta, orCreating: emptyMeta) { meta in
                // 版を表す4バイトがあるのがふつうだが、QuickTime の形にはない
                let prefix = meta.dropFirst(4).prefix(4) == Data("hdlr".utf8) ? 0 : 4
                return try meta.prefix(prefix) + updating("ilst", in: Data(meta.dropFirst(prefix)), orCreating: Data()) { list in
                    try apply(changes, toList: list)
                }
            }
        }
        let growth = new.count - payload.count
        if growth != 0 { new = try movingSound(in: new, from: old.range.upperBound, by: growth) }
        return [file[..<old.range.lowerBound], try Box(type: "moov", payload: new).data, file[old.range.upperBound...]]
    }

    // MARK: - 曲名など

    private static let emptyMeta: Data = {
        // 版、hdlr の箱（iTunes が付けるものと同じ）
        let handler = Data(count: 8) + Data("mdirappl".utf8) + Data(count: 9)
        return Data(count: 4) + Data(bigEndian: UInt32(handler.count + 8)) + Data("hdlr".utf8) + handler
    }()

    private static func apply(_ changes: SongChanges, toList list: Data) throws -> Data {
        let (old, rest) = try boxes(in: list)
        var items = old
        for field in SongChanges.Field.allCases {
            guard let text = changes.texts[field] else { continue }
            switch field {
            case .title: try set("©nam", to: Data(text.utf8), kind: 1)
            case .artist: try set("©ART", to: Data(text.utf8), kind: 1)
            case .album: try set("©alb", to: Data(text.utf8), kind: 1)
            case .albumArtist: try set("aART", to: Data(text.utf8), kind: 1)
            case .year: try set("©day", to: Data(text.utf8), kind: 1)
            case .track: try set("trkn", to: trackNumber(text), kind: 0)
            }
        }
        // 13 は JPEG
        if let artwork = changes.artwork { try set("covr", to: artwork, kind: 13) }
        return try joined(items) + rest

        func set(_ type: String, to value: Data, kind: UInt32) throws {
            items.removeAll { $0.type == type }
            guard !value.isEmpty else { return }
            let content = Data(bigEndian: kind) + Data(count: 4) + value
            items.append(Box(type: type, payload: try Box(type: "data", payload: content).data))
        }

        /// 「3」か「3/12」。全体の曲数が書いていなければ、前のものを残す。
        func trackNumber(_ text: String) throws -> Data {
            guard !text.isEmpty else { return Data() }
            let numbers = text.split(separator: "/", omittingEmptySubsequences: false).map { UInt16($0.trimmingCharacters(in: .whitespaces)) }
            guard let number = numbers[0], number > 0, numbers.count <= 2 else {
                throw FileProblem(name: text, reason: "トラック番号には、数字を入れてください。")
            }
            // 箱の見出し（8バイト）と、種類など（8バイト）のあとに、2バイトずつ 0、番号、全体の数、0 が並ぶ
            let old = items.first { $0.type == "trkn" }?.payload.dropFirst(20).prefix(2).bigEndianInteger ?? 0
            let total = numbers.count == 2 ? numbers[1] ?? 0 : UInt16(old)
            return Data(count: 2) + Data(bigEndian: number) + Data(bigEndian: total) + Data(count: 2)
        }
    }

    // MARK: - 箱

    /// 一番外側の箱。大きいので、中身は取り出さない。
    private static func topLevelBoxes(in file: Data) throws -> [(type: String, range: Range<Int>, headerLength: Int)] {
        var result: [(type: String, range: Range<Int>, headerLength: Int)] = []
        var start = file.startIndex
        while file.endIndex - start >= 8 {
            var size = file[start..<(start + 4)].bigEndianInteger
            var headerLength = 8
            if size == 1, file.endIndex - start >= 16 {
                // 4 GB を超えるときの書き方
                size = Int(clamping: file[(start + 8)..<(start + 16)].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
                headerLength = 16
            } else if size == 0 {
                size = file.endIndex - start
            }
            guard size >= headerLength, size <= file.endIndex - start else { throw Unreadable() }
            result.append((name(file[(start + 4)..<(start + 8)]), start..<(start + size), headerLength))
            start += size
        }
        return result
    }

    /// - Returns: 中に並んでいる箱と、最後に残った、箱ではない部分。
    private static func boxes(in data: Data) throws -> ([Box], rest: Data) {
        var result: [Box] = []
        var start = data.startIndex
        while data.endIndex - start >= 8 {
            let size = data[start..<(start + 4)].bigEndianInteger
            // 終わりの印
            if size == 0 { break }
            guard size >= 8, size <= data.endIndex - start else { throw Unreadable() }
            result.append(Box(type: name(data[(start + 4)..<(start + 8)]), payload: Data(data[(start + 8)..<(start + size)])))
            start += size
        }
        return (result, Data(data[start...]))
    }

    private static func joined(_ boxes: [Box]) throws -> Data {
        try boxes.reduce(into: Data()) { $0 += try $1.data }
    }

    private static func name(_ bytes: Data) -> String {
        String(data: bytes, encoding: .isoLatin1) ?? ""
    }

    /// 最初の `type` の箱の中身を変える。なければ作る。
    private static func updating(
        _ type: String, in data: Data, orCreating empty: Data, with update: (Data) throws -> Data
    ) throws -> Data {
        let (old, rest) = try boxes(in: data)
        var items = old
        let index = items.firstIndex { $0.type == type } ?? items.endIndex
        if index == items.endIndex { items.append(Box(type: type, payload: empty)) }
        items[index].payload = try update(items[index].payload)
        return try joined(items) + rest
    }

    /// 音の場所を書いた表（stco、co64）を直す。`position` より後ろにある音だけが、`distance` だけ動く。
    private static func movingSound(in data: Data, from position: Int, by distance: Int) throws -> Data {
        let (old, rest) = try boxes(in: data)
        var items = old
        for index in items.indices {
            switch items[index].type {
            case "trak", "mdia", "minf", "stbl":
                items[index].payload = try movingSound(in: items[index].payload, from: position, by: distance)
            case "stco", "co64":
                let table = items[index].payload
                let width = items[index].type == "stco" ? 4 : 8
                guard table.count >= 8, table[4..<8].bigEndianInteger <= (table.count - 8) / width else { throw Unreadable() }
                var moved = Data(table.prefix(8))
                for entry in 0..<table[4..<8].bigEndianInteger {
                    let start = 8 + entry * width
                    let offset = table[start..<(start + width)].bigEndianInteger
                    let new = offset >= position ? offset &+ distance : offset
                    if width == 4 {
                        guard let short = UInt32(exactly: new) else { throw Unreadable() }
                        moved += Data(bigEndian: short)
                    } else {
                        moved += Data(bigEndian: Int64(new))
                    }
                }
                items[index].payload = moved + table.dropFirst(moved.count)
            default:
                break
            }
        }
        return try joined(items) + rest
    }
}
