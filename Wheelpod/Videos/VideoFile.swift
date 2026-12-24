import Foundation

/// 動画のファイルの見分け方。
nonisolated enum VideoFile {
    /// Rockbox で再生できる形式。
    private static let rockboxExtensions: Set<String> = ["mpg", "mpeg", "mpv", "m2v"]
    /// iPod に入れるときに、Rockbox で再生できる形式に変換するもの。
    static let convertibleExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "avi"]

    static func isVideo(_ file: URL) -> Bool {
        needsConversion(file) || rockboxExtensions.contains(file.pathExtension.lowercased())
    }

    static func needsConversion(_ file: URL) -> Bool {
        convertibleExtensions.contains(file.pathExtension.lowercased())
    }
}
