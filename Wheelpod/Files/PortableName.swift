import Foundation

/// iPod でも使える名前。
///
/// FAT32 で使えない記号を含む名前で書き込むと、macOS が別の文字に置き換えるので、Rockbox で正しく表示できない。
/// Mac のライブラリも同じ名前にそろえて、iPod と同じ構成を保つ。
nonisolated enum PortableName {
    /// 使えない記号と、代わりに使う形の似た全角の記号。
    private static let replacements: [Unicode.Scalar: Unicode.Scalar] = [
        "\"": "＂", "*": "＊", "/": "／", "<": "＜", ">": "＞", "?": "？", "\\": "＼", "|": "｜",
        // Finder で「/」を含む名前は、ファイルシステムの中では「:」になっている
        ":": "／",
    ]

    /// - Parameter maxLength: UTF-8 のバイト数の上限。超える分は、後ろを削る。
    static func make(from name: String, maxLength: Int = .max) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.precomposedStringWithCanonicalMapping.unicodeScalars {
            guard scalar.value >= 0x20, scalar.value != 0x7F else { continue }
            scalars.append(replacements[scalar] ?? scalar)
        }
        var result = String(scalars)
        while result.utf8.count > maxLength {
            result.removeLast()
        }
        // Rockbox は、末尾が「.」か空白の名前を正しく扱えない
        while result.hasSuffix(".") || result.hasSuffix(" ") {
            result.removeLast()
        }
        return result.isEmpty ? "_" : result
    }
}
