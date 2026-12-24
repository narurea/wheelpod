/// 曲を保存する形式。
nonisolated enum SongFormat: String, CaseIterable, Identifiable, Sendable {
    case m4a
    case mp3At320 = "mp3-320"
    case mp3At192 = "mp3-192"
    case mp3At128 = "mp3-128"

    var id: Self { self }

    /// 画面に出す名前。
    var name: String {
        switch self {
        case .m4a: "M4A（元の音質）"
        case .mp3At320: "MP3 320 kbps"
        case .mp3At192: "MP3 192 kbps"
        case .mp3At128: "MP3 128 kbps"
        }
    }

    var fileExtension: String { self == .m4a ? "m4a" : "mp3" }

    /// yt-dlp に選ばせる音声。
    var source: String {
        // iPod で軽く再生できる AAC-LC があれば、変換せずに使う
        self == .m4a ? "ba[acodec=mp4a.40.2]/ba/b" : "ba/b"
    }

    /// 音声の変換のしかたを、ffmpeg に伝える引数。
    ///
    /// - Parameter codec: yt-dlp が答えた、元の音声の種類。
    func conversion(from codec: String) -> [String] {
        switch self {
        case .m4a where codec == "mp4a.40.2": ["-c:a", "copy"]
        case .m4a: ["-c:a", "aac_at", "-b:a", "256k"]
        case .mp3At320: ["-c:a", "libmp3lame", "-b:a", "320k"]
        case .mp3At192: ["-c:a", "libmp3lame", "-b:a", "192k"]
        case .mp3At128: ["-c:a", "libmp3lame", "-b:a", "128k"]
        }
    }
}
