import Foundation

/// 曲の取り込みに使うツールの場所。
nonisolated struct Toolbox: Sendable {
    let ytdlp: URL
    let deno: URL
    let ffmpeg: URL
}

nonisolated extension Toolbox {
    /// アプリの中から更新した yt-dlp を置くフォルダ。アプリの中に置くと、アプリの署名が壊れる。
    static let ytdlpUpdates = URL.applicationSupportDirectory.appending(components: "Wheelpod", "yt-dlp")
    static let ytdlpFileName = "yt-dlp_macos"

    /// アプリに同梱したツールのフォルダ。
    static let bundled = Bundle.main.bundleURL.appending(path: "Contents/Resources/Tools")

    /// いま使うツール。
    static var current: Toolbox {
        Toolbox(bundled: bundled, updates: ytdlpUpdates)
    }

    /// 同梱したツールから、「ダウンロードしたもの」の印を外す。
    ///
    /// ブラウザで落としたアプリは、中のファイルにも印が付く。アプリ本体は、ユーザーが開くのを認めれば動くが、
    /// 中のツールは、印が残っていると macOS に止められる。
    static func removeDownloadMarks(in folder: URL = bundled) {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
        for case let file as URL in files {
            removexattr(file.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }

    /// yt-dlp は、アプリに同梱したものと更新したもののうち、新しい方を使う。どちらも、番号を名前にしたフォルダに入っている。
    init(bundled: URL, updates: URL) {
        let bundledYTDLP = bundled.appending(component: "yt-dlp")
        let newest = [bundledYTDLP, updates]
            .flatMap { folder in
                let versions = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                return versions.map { folder.appending(component: $0) }
            }
            .filter { FileManager.default.isExecutableFile(atPath: $0.appending(component: Self.ytdlpFileName).path) }
            .max { Self.isVersion($0.lastPathComponent, olderThan: $1.lastPathComponent) }
        ytdlp = (newest ?? bundledYTDLP).appending(component: Self.ytdlpFileName)
        deno = bundled.appending(component: "deno")
        ffmpeg = bundled.appending(component: "ffmpeg")
    }

    var ytdlpVersion: String { ytdlp.deletingLastPathComponent().lastPathComponent }

    /// いまは使っていない、更新した yt-dlp を消す。動いているものを消さないように、アプリを開いたときに行う。
    static func removeUnusedUpdates() {
        let version = current.ytdlpVersion
        let isUpdate = current.ytdlp.path.hasPrefix(ytdlpUpdates.path + "/")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: ytdlpUpdates.path)) ?? []
        where !isUpdate || name != version {
            try? FileManager.default.removeItem(at: ytdlpUpdates.appending(component: name))
        }
    }

    static func isVersion(_ version: String, olderThan other: String) -> Bool {
        version.compare(other, options: .numeric) == .orderedAscending
    }

    /// yt-dlp を動かす。ユーザーが自分で入れた設定やプラグインは使わない。
    @concurrent
    func runYTDLP(_ arguments: [String], in folder: URL, onLine: (Data) -> Void = { _ in }) async throws {
        let caches = URL.cachesDirectory.appending(component: Bundle.main.bundleIdentifier ?? "Wheelpod")
        let common = [
            "--ignore-config", "--no-plugin-dirs", "--no-warnings",
            // 動画のリンクに再生リストの番号が付いていても、その動画だけを取り込む
            "--no-playlist",
            "--cache-dir", caches.appending(component: "yt-dlp").path,
            "--no-js-runtimes", "--js-runtimes", "deno:" + deno.path,
            "--ffmpeg-location", ffmpeg.path,
        ]
        try await ToolRun.run(
            ytdlp, common + arguments, in: folder,
            environment: ["DENO_DIR": caches.appending(component: "deno").path], onLine: onLine
        )
    }
}
