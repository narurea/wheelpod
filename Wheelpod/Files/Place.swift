import Foundation
import System

/// ファイルを置く場所。Mac のライブラリか、つないだ iPod。
nonisolated struct Place: Hashable, Sendable {
    enum Kind: Sendable {
        case library
        case device
    }

    /// Rockbox が開けるパスの長さ。先頭の「/」も含めた UTF-8 のバイト数。
    static let maxRockboxPathLength = 259
    static let tooLongMessage = "名前が長すぎて、Rockbox で開けません。"

    let kind: Kind
    let root: URL

    /// 音楽を入れるフォルダ。
    var musicFolder: URL { root.appending(component: "Music") }

    /// 動画を入れるフォルダ。
    var videoFolder: URL { root.appending(component: "Videos") }

    /// 置き場所を決めずに加えたものを入れるフォルダ。
    func defaultFolder(for url: URL) -> URL { VideoFile.isVideo(url) ? videoFolder : musicFolder }

    /// Rockbox がプレイリストを探すフォルダ。
    var playlistFolder: URL { root.appending(component: "Playlists") }

    /// `root` から見たパス。`root` の外にあれば `nil`。
    func components(of url: URL) -> [String]? {
        let rootComponents = root.standardized.pathComponents
        let components = url.standardized.pathComponents
        guard components.starts(with: rootComponents) else { return nil }
        return Array(components.dropFirst(rootComponents.count))
    }

    /// Rockbox で開ける長さのパスか。Mac のライブラリでは、いつも `true`。
    func canOpen(_ url: URL) -> Bool {
        guard kind == .device, let components = components(of: url) else { return true }
        let path = "/" + components.joined(separator: "/")
        return path.precomposedStringWithCanonicalMapping.utf8.count <= Self.maxRockboxPathLength
    }

    /// ライブラリのフォルダがなければ作る。
    func prepare() throws {
        guard kind == .library else { return }
        try FileManager.default.createDirectory(at: musicFolder, withIntermediateDirectories: true)
    }

    func makeFolder(at url: URL) throws {
        guard mkdir(url.path, 0o755) == 0 else { throw Errno(rawValue: errno) }
        removeAppleDouble(of: url)
    }

    /// 名前や場所を変える。変えた先に同じ名前のファイルがあると、置き換わる。
    func rename(_ source: URL, to destination: URL) throws {
        guard Darwin.rename(source.path, destination.path) == 0 else { throw Errno(rawValue: errno) }
        removeAppleDouble(of: destination)
    }

    /// 途中で iPod が抜けても前の内容が残るように、別のファイルに最後まで書いてから、入れ替える。
    /// - Parameter prepare: 書き終わって、入れ替える直前に行うこと。
    func write(_ contents: Data, to url: URL, beforeReplacing prepare: () throws -> Void = {}) throws {
        let staged = root.appending(component: ".wheelpod-\(url.pathExtension)")
        let output = try FileDescriptor.open(
            FilePath(staged.path), .writeOnly, options: [.create, .truncate], permissions: [.ownerReadWrite, .groupRead, .otherRead]
        )
        do {
            try output.closeAfter {
                _ = try output.writeAll(contents)
                guard fsync(output.rawValue) == 0 else { throw Errno(rawValue: errno) }
            }
            try prepare()
            try rename(staged, to: url)
        } catch {
            unlink(staged.path)
            throw error
        }
    }

    /// Mac ではゴミ箱に移し、iPod では完全に消す。
    func remove(_ url: URL) throws {
        switch kind {
        case .library: try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        case .device: try FileManager.default.removeItem(at: url)
        }
    }

    /// macOS が FAT32 に書き出す「._名前」のファイルを消す。
    ///
    /// 残しておくと、Rockbox 4.0 のデータベースが曲として読み込むことがある。中身はファイルの属性で、iPod では使わない。
    private func removeAppleDouble(of url: URL) {
        guard kind == .device else { return }
        unlink(url.deletingLastPathComponent().appending(component: "._" + url.lastPathComponent).path)
    }

    /// 書き込んだ内容を、確実に iPod のディスクへ送る。
    func flush() {
        guard kind == .device else { return }
        sync_volume_np(root.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)
    }
}
