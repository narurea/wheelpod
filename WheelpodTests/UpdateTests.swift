import CryptoKit
import Foundation
import Testing

/// 偽物の yt-dlp で、更新の流れを確かめる。
nonisolated final class UpdateTests: Sendable {
    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
    private var bundled: URL { folder.appending(component: "Tools") }
    private var updates: URL { folder.appending(component: "Updates") }

    init() throws {
        try makeTool(version: "2026.01.01", in: bundled.appending(components: "yt-dlp", "2026.01.01"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @concurrent @Test func 新しい版を入れると_それを使う() async throws {
        #expect(Toolbox(bundled: bundled, updates: updates).ytdlpVersion == "2026.01.01")
        try await release("2026.02.01").install(in: updates)
        #expect(Toolbox(bundled: bundled, updates: updates).ytdlpVersion == "2026.02.01")
        // アプリの方が新しくなったら、アプリに入っているものに戻る
        try makeTool(version: "2026.03.01", in: bundled.appending(components: "yt-dlp", "2026.03.01"))
        #expect(Toolbox(bundled: bundled, updates: updates).ytdlpVersion == "2026.03.01")
    }

    @concurrent @Test func 壊れたファイルや_起動できない版は入れない() async throws {
        let good = try release("2026.02.01")
        let changed = YTDLPRelease.Asset(name: good.assets[0].name, url: good.assets[0].url, digest: "sha256:0")
        await #expect(throws: FileProblem.self) { try await YTDLPRelease(version: "2026.02.01", assets: [changed]).install(in: self.updates) }
        await #expect(throws: FileProblem.self) { try await YTDLPRelease(version: "2026.02.02", assets: good.assets).install(in: self.updates) }
        #expect(Toolbox(bundled: bundled, updates: updates).ytdlpVersion == "2026.01.01")
    }

    @Test func GitHubの答えを読み取れる() throws {
        let release = try JSONDecoder().decode(YTDLPRelease.self, from: Data("""
            {"tag_name": "2026.12.12", "name": "yt-dlp 2026.12.12", "assets": [
                {"name": "yt-dlp_macos.zip", "size": 1, "digest": "sha256:29148c",
                 "browser_download_url": "https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.12/yt-dlp_macos.zip"}
            ]}
            """.utf8))
        #expect(release.version == "2026.12.12")
        #expect(release.assets.first?.digest == "sha256:29148c")
    }

    // MARK: - 道具

    private func makeTool(version: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tool = folder.appending(component: Toolbox.ytdlpFileName)
        try Data("#!/bin/sh\necho \(version)\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    }

    private func release(_ version: String) throws -> YTDLPRelease {
        let source = folder.appending(components: "Site", version)
        try makeTool(version: version, in: source)
        let zip = folder.appending(components: "Site", "\(version).zip")
        let process = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-c", "-k", source.path, zip.path])
        process.waitUntilExit()
        let hash = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        let asset = YTDLPRelease.Asset(name: Toolbox.ytdlpFileName + ".zip", url: zip, digest: "sha256:" + hash)
        return YTDLPRelease(version: version, assets: [asset])
    }
}
