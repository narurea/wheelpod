import Foundation

/// MP3 の先頭にある、曲名などの入った部分（ID3v2）。
///
/// 変えない項目は、歌詞なども含めて、中身をそのまま残す。
nonisolated struct ID3Tag {
    struct Frame {
        var id: String
        var flags: [UInt8] = [0, 0]
        var body: Data
    }

    struct Unreadable: Error {}

    /// ID3v2.3 か 2.4。古い 2.2 は、読み込むときに 2.3 に直す。
    private(set) var version = 3
    private(set) var frames: [Frame] = []
    /// 元のファイルでの長さ。
    private(set) var length = 0

    /// `file` から読み取る。なければ、空のものを作る。
    init(in file: Data) throws {
        let bytes = Data(file.prefix(10))
        guard bytes.count == 10, bytes.starts(with: Data("ID3".utf8)) else { return }
        let original = Int(bytes[3])
        let flags = bytes[5]
        let size = Self.synchsafe(bytes[6..<10])
        length = 10 + size + (original == 4 && flags & 0x10 != 0 ? 10 : 0)
        // 2.2 の 0x40 は圧縮の印で、開き方が決まっていない
        guard (2...4).contains(original), length <= file.count, original > 2 || flags & 0x40 == 0 else { throw Unreadable() }
        version = max(original, 3)

        let isUnsynchronized = flags & 0x80 != 0
        var body = Data(file.dropFirst(10).prefix(size))
        if isUnsynchronized, original < 4 { body = Self.removingUnsynchronization(from: body) }
        var position = 0
        if original > 2, flags & 0x40 != 0 {
            guard body.count >= 4 else { throw Unreadable() }
            position = original == 3 ? 4 + body.prefix(4).bigEndianInteger : Self.synchsafe(body.prefix(4))
        }

        let idLength = original == 2 ? 3 : 4
        let headerLength = original == 2 ? 6 : 10
        while position + headerLength <= body.count, body[position] != 0 {
            guard Self.isFrameID(in: body, at: position, length: idLength) else { throw Unreadable() }
            let id = String(decoding: body[position..<(position + idLength)], as: UTF8.self)
            let start = position + headerLength
            let sizeBytes = body[(position + idLength)..<(position + 2 * idLength)]
            let size = original == 4 ? Self.frameSize(sizeBytes, in: body, from: start) : sizeBytes.bigEndianInteger
            guard size <= body.count - start else { throw Unreadable() }
            var frame = Frame(id: id, body: Data(body[start..<(start + size)]))
            if original > 2 { frame.flags = Array(body[(position + 8)..<(position + 10)]) }
            if original == 4, isUnsynchronized || frame.flags[1] & 0x02 != 0 {
                frame.body = Self.removingUnsynchronization(from: frame.body)
                frame.flags[1] &= ~0x02
            }
            if original == 2 {
                if let upgraded = Self.upgrading(frame) { frames.append(upgraded) }
            } else {
                frames.append(frame)
            }
            position = start + size
        }
    }

    /// ファイルに書き込む形。
    var data: Data {
        get throws {
            var body = Data()
            for frame in frames {
                let size = frame.body.count
                body += Data(frame.id.utf8)
                body += version == 4 ? Self.synchsafeBytes(size) : Data(bigEndian: UInt32(size))
                body += Data(frame.flags) + frame.body
            }
            guard body.count < 1 << 28 else { throw Unreadable() }
            return Data("ID3".utf8) + [UInt8(version), 0, 0] + Self.synchsafeBytes(body.count) + body
        }
    }

    // MARK: - 書き換え

    mutating func apply(_ changes: SongChanges) {
        for field in SongChanges.Field.allCases {
            guard let text = changes.texts[field] else { continue }
            switch field {
            case .title: setText(text, of: "TIT2")
            case .artist: setText(text, of: "TPE1")
            case .album: setText(text, of: "TALB")
            case .albumArtist: setText(text, of: "TPE2")
            case .track: setText(text, of: "TRCK")
            case .year:
                // 月日や、もう一方の版の年が残っていると、食い違ってしまう
                frames.removeAll { ["TYER", "TDRC", "TDAT", "TIME"].contains($0.id) }
                setText(text, of: version == 4 ? "TDRC" : "TYER")
            }
        }
        if let artwork = changes.artwork {
            frames.removeAll { $0.id == "APIC" }
            // 3 は、表のジャケット
            frames.append(Frame(id: "APIC", body: Data([0]) + Data("image/jpeg".utf8) + [0, 3, 0] + artwork))
        }
    }

    private mutating func setText(_ text: String, of id: String) {
        frames.removeAll { $0.id == id }
        guard !text.isEmpty else { return }
        // UTF-8 が使えるのは 2.4 だけ
        let body = version == 4
            ? Data([3]) + Data(text.utf8)
            : Data([1, 0xFF, 0xFE]) + text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        frames.append(Frame(id: id, body: body))
    }

    // MARK: - 読み取り

    /// 上の桁から7ビットずつ入った数。
    private static func synchsafe(_ bytes: Data) -> Int {
        bytes.reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    }

    private static func synchsafeBytes(_ value: Int) -> Data {
        Data([21, 14, 7, 0].map { UInt8(value >> $0 & 0x7F) })
    }

    /// 音の始まりと間違えないように、FF のあとに足してある 00 を取り除く。
    private static func removingUnsynchronization(from data: Data) -> Data {
        var result = Data(capacity: data.count)
        var previous: UInt8 = 0
        for byte in data {
            if previous != 0xFF || byte != 0 { result.append(byte) }
            previous = byte
        }
        return result
    }

    private static func isFrameID(in body: Data, at position: Int, length: Int) -> Bool {
        guard position + length <= body.count else { return false }
        return body[position..<(position + length)].allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }
    }

    /// 2.4 の項目の長さ。昔の iTunes は、決まりと違って、ふつうの数で書いていた。
    private static func frameSize(_ bytes: Data, in body: Data, from start: Int) -> Int {
        let (size, plain) = (synchsafe(bytes), bytes.bigEndianInteger)
        func isEnd(_ position: Int) -> Bool {
            position == body.count || position < body.count && body[position] == 0
                || isFrameID(in: body, at: position, length: 4)
        }
        return !isEnd(start + size) && isEnd(start + plain) ? plain : size
    }

    private static let upgradedIDs = [
        "TT1": "TIT1", "TT2": "TIT2", "TT3": "TIT3", "TP1": "TPE1", "TP2": "TPE2", "TP3": "TPE3", "TP4": "TPE4",
        "TAL": "TALB", "TRK": "TRCK", "TPA": "TPOS", "TYE": "TYER", "TDA": "TDAT", "TIM": "TIME", "TCO": "TCON",
        "TCM": "TCOM", "TXT": "TEXT", "TCR": "TCOP", "TPB": "TPUB", "TEN": "TENC", "TSS": "TSSE", "TBP": "TBPM",
        "TLE": "TLEN", "TLA": "TLAN", "TRC": "TSRC", "TOA": "TOPE", "TOT": "TOAL", "TOR": "TORY", "TCP": "TCMP",
        "TST": "TSOT", "TSP": "TSOP", "TSA": "TSOA", "TS2": "TSO2", "TSC": "TSOC", "TXX": "TXXX", "WXX": "WXXX",
        "COM": "COMM", "ULT": "USLT", "SLT": "SYLT", "UFI": "UFID", "POP": "POPM", "CNT": "PCNT",
    ]

    /// 2.2 の項目を 2.3 の形にする。2.3 にないものは `nil`。
    private static func upgrading(_ frame: Frame) -> Frame? {
        guard frame.id == "PIC" else { return upgradedIDs[frame.id].map { Frame(id: $0, body: frame.body) } }
        // 文字コード（1バイト）、画像の形式（3バイト）、種類、説明、画像の順に入っている
        guard frame.body.count > 5 else { return nil }
        let type = frame.body[1..<4] == Data("PNG".utf8) ? "image/png" : "image/jpeg"
        return Frame(id: "APIC", body: frame.body.prefix(1) + Data(type.utf8) + [0] + frame.body.dropFirst(4))
    }
}

nonisolated extension Data {
    var bigEndianInteger: Int { reduce(0) { $0 << 8 | Int($1) } }

    init(bigEndian value: some FixedWidthInteger) {
        self = Swift.withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}
