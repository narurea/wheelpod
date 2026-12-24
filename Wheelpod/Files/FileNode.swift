import Foundation
import Observation

/// 一覧に出すファイル1つ。フォルダの中身は、開いたときに読み込む。
@Observable
final class FileNode {
    /// 名前や大きさが変わったら、情報欄に出し直す。
    var item: FileItem
    @ObservationIgnored private(set) weak var parent: FileNode?
    /// まだ読み込んでいなければ `nil`。
    @ObservationIgnored private(set) var children: [FileNode]?
    @ObservationIgnored var isExpanded = false

    init(item: FileItem, parent: FileNode? = nil) {
        self.item = item
        self.parent = parent
    }

    /// 中身を入れ替える。前からあるものは、開いているかどうかを保つために使い回す。
    func setChildren(_ items: [FileItem]) {
        let existing = Dictionary((children ?? []).map { ($0.item.name, $0) }, uniquingKeysWith: { first, _ in first })
        children = items.map { item in
            guard let node = existing[item.name], node.item.isFolder == item.isFolder else {
                return FileNode(item: item, parent: self)
            }
            node.item = item
            return node
        }
    }

    func unloadChildren() {
        children = nil
    }

    var ancestors: some Sequence<FileNode> {
        sequence(first: self, next: \.parent).dropFirst()
    }
}
