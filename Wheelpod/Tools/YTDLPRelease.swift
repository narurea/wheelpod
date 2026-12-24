import CryptoKit
import Foundation

/// GitHub で公開されている yt-dlp の版。
nonisolated struct YTDLPRelease: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let url: URL
        /// 「sha256:」に続けて、中身のハッシュが入る。
        let digest: String

        enum CodingKeys: String, CodingKey {
            case name, digest
            case url = "browser_download_url"
        }
    }

    let version: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case version = "tag_name"
        case assets
    }

    private static let latestURL = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!

    @concurrent
    static func latest() async throws -> YTDLPRelease {
        let (data, response) = try await URLSession.shared.data(from: latestURL)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw FileProblem(name: "yt-dlp", reason: "GitHub から情報を取得できませんでした（HTTP \(status)）。")
        }
        return try JSONDecoder().decode(YTDLPRelease.self, from: data)
    }

    /// ダウンロードして、使えることを確かめてから、`folder` の中の「版の番号」のフォルダに置く。
    @concurrent
    func install(in folder: URL) async throws {
        guard let asset = assets.first(where: { $0.name == Toolbox.ytdlpFileName + ".zip" }) else {
            throw FileProblem(name: "yt-dlp", reason: "Mac 用のファイルが見つかりませんでした。")
        }
        let (zip, _) = try await URLSession.shared.download(from: asset.url)
        defer { try? FileManager.default.removeItem(at: zip) }
        let hash = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe))
        guard asset.digest == "sha256:" + hash.map({ String(format: "%02x", $0) }).joined() else {
            throw FileProblem(name: "yt-dlp", reason: "ダウンロードしたファイルが壊れています。もう一度試してください。")
        }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let work = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true
        )
        defer { try? FileManager.default.removeItem(at: work) }
        let unpacked = work.appending(component: version)
        try await ToolRun.run(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path, unpacked.path], in: work)
        var answer = ""
        try await ToolRun.run(unpacked.appending(component: Toolbox.ytdlpFileName), ["--version"], in: work) { line in
            answer = String(decoding: line, as: UTF8.self)
        }
        guard answer == version else {
            throw FileProblem(name: "yt-dlp", reason: "新しい版を起動できませんでした。")
        }
        let destination = folder.appending(component: version)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: unpacked, to: destination)
    }
}
