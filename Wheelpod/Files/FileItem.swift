import Foundation

/// ファイルかフォルダ1つ。
nonisolated struct FileItem: Hashable, Sendable {
    let url: URL
    /// 画面に出す名前。濁点などの表し方は NFC にそろえる。
    let name: String
    let isFolder: Bool
    let size: Int64
    let modified: Date

    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]

    /// 見つからなければ `nil`。
    init?(url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: Self.keys) else { return nil }
        self.init(url: url, values: values)
    }

    /// 大きさや変更日を調べていないフォルダ。
    init(folder url: URL) {
        self.url = url
        name = Self.name(of: url)
        isFolder = true
        size = 0
        modified = .distantPast
    }

    private init(url: URL, values: URLResourceValues) {
        self.url = url
        name = Self.name(of: url)
        isFolder = values.isDirectory ?? false
        size = Int64(values.fileSize ?? 0)
        modified = values.contentModificationDate ?? .distantPast
    }

    static func name(of url: URL) -> String {
        url.lastPathComponent.precomposedStringWithCanonicalMapping
    }

    var order: FileOrder { FileOrder(isFolder: isFolder, name: name) }

    /// フォルダの中身。フォルダを先に、名前の順に並べる。
    ///
    /// 「.」で始まるものと、隠し属性の付いたものは除く。
    static func contents(of folder: URL) throws -> [FileItem] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            .compactMap { url in
                guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
                return FileItem(url: folder.appending(component: url.lastPathComponent), values: values)
            }
            .sorted { $0.order < $1.order }
    }
}

/// 一覧での順番。フォルダを先に、名前の順に並べる。
nonisolated struct FileOrder: Comparable {
    let isFolder: Bool
    let name: String

    static func < (first: FileOrder, second: FileOrder) -> Bool {
        if first.isFolder != second.isFolder { return first.isFolder }
        return first.name.localizedStandardCompare(second.name) == .orderedAscending
    }
}
