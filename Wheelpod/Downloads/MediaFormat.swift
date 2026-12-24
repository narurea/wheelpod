/// 取り込んだ曲や動画を保存する形式。
nonisolated enum MediaFormat: String, CaseIterable, Identifiable, Sendable {
    case m4a
    case mp3At320 = "mp3-320"
    case mp3At192 = "mp3-192"
    case mp3At128 = "mp3-128"
    case mp4

    static let songs = allCases.filter { !$0.isVideo }
    static let videos = allCases.filter(\.isVideo)

    var id: Self { self }
    var isVideo: Bool { self == .mp4 }

    /// 画面に出す名前。
    var name: String {
        switch self {
        case .m4a: "M4A（元の音質）"
        case .mp3At320: "MP3 320 kbps"
        case .mp3At192: "MP3 192 kbps"
        case .mp3At128: "MP3 128 kbps"
        case .mp4: "動画 MP4（1080p まで）"
        }
    }

    /// 画面で使う、取り込むものの呼び方と数え方。
    var noun: String { isVideo ? "動画" : "曲" }
    func number(_ count: Int) -> String { isVideo ? "\(count) 本" : "\(count) 曲" }
    func counted(_ count: Int) -> String { isVideo ? "\(count) 本の動画" : "\(count) 曲" }

    var fileExtension: String {
        switch self {
        case .m4a: "m4a"
        case .mp3At320, .mp3At192, .mp3At128: "mp3"
        case .mp4: "mp4"
        }
    }

    /// yt-dlp に選ばせるもの。
    var source: String {
        switch self {
        // iPod で軽く再生できる AAC-LC があれば、変換せずに使う
        case .m4a: "ba[acodec=mp4a.40.2]/ba/b"
        case .mp3At320, .mp3At192, .mp3At128: "ba/b"
        // Mac の標準のアプリで見られる H.264 を選ぶ。AV1 は、iPod 用に変換できない。映像と音声は、別のファイルで届く
        case .mp4:
            "(bv[vcodec^=avc1][height<=1080]/b[vcodec^=avc1][height<=1080]/bv[vcodec!^=av01][height<=1080]/b[height<=1080]/b/bv),"
                + "(ba[acodec=mp4a.40.2]/ba)"
        }
    }

    /// 音声の変換のしかたを、ffmpeg に伝える引数。
    ///
    /// - Parameter codec: yt-dlp が答えた、元の音声の種類。
    func conversion(from codec: String) -> [String] {
        switch self {
        case .m4a where codec == "mp4a.40.2", .mp4 where codec == "mp4a.40.2": ["-c:a", "copy"]
        case .m4a, .mp4: ["-c:a", "aac_at", "-b:a", "256k"]
        case .mp3At320: ["-c:a", "libmp3lame", "-b:a", "320k"]
        case .mp3At192: ["-c:a", "libmp3lame", "-b:a", "192k"]
        case .mp3At128: ["-c:a", "libmp3lame", "-b:a", "128k"]
        }
    }
}
