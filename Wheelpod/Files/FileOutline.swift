import SwiftUI
import UniformTypeIdentifiers

/// ファイルの一覧。フォルダを開くと、その中身が下に続く。
struct FileOutline: NSViewRepresentable {
    let browser: FileBrowser
    var copyTargets: [CopyTarget] = []
    var playlistTargets: [PlaylistTarget] = []
    /// 曲を選ぶだけにして、名前の変更や移動などをできなくするか。
    var isPicker = false

    func makeCoordinator() -> FileOutlineController {
        FileOutlineController(browser: browser, isPicker: isPicker)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.copyTargets = copyTargets
        context.coordinator.playlistTargets = playlistTargets
    }
}

final class FileOutlineController: NSObject {
    private enum Column: String, CaseIterable {
        case name = "名前"
        /// 検索しているときだけ、変更日の代わりに出す。
        case location = "場所"
        case modified = "変更日"
        case size = "サイズ"

        var identifier: NSUserInterfaceItemIdentifier { .init(rawValue) }

        /// 名前の列は、これより広いところでは、ウインドウに合わせて広がる。
        var width: CGFloat {
            switch self {
            case .name: 160
            case .location, .modified: 140
            case .size: 80
            }
        }
    }

    let scrollView = NSScrollView()
    let outlineView = FileOutlineView()
    var copyTargets: [CopyTarget] = []
    var playlistTargets: [PlaylistTarget] = []

    private let browser: FileBrowser
    private let isPicker: Bool
    /// ドラッグしている間は何度も聞かれるので、中身を覚えておく。
    private var dragged: (session: Int, urls: [URL])?

    init(browser: FileBrowser, isPicker: Bool = false) {
        self.browser = browser
        self.isPicker = isPicker
        super.init()

        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: column.identifier)
            tableColumn.title = column.rawValue
            tableColumn.width = column.width
            // 狭いウインドウでも、名前が読めるようにする。入り切らない列は、横にスクロールして見る
            if column == .name { tableColumn.minWidth = column.width }
            outlineView.addTableColumn(tableColumn)
        }
        outlineView.outlineTableColumn = outlineView.tableColumns.first
        outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outlineView.autoresizesOutlineColumn = false
        outlineView.allowsMultipleSelection = true
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.rowHeight = 24
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.doubleAction = #selector(openClickedItem)
        outlineView.onSpace = { [weak self] in self?.browser.togglePlayback() }
        if !isPicker {
            outlineView.onReturn = { [weak self] in self?.browser.beginRenamingSelection() }
            outlineView.registerForDraggedTypes([.fileURL])
            outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
            // Finder に出すときは、ライブラリからなくならないように、いつもコピーにする
            outlineView.setDraggingSourceOperationMask(.copy, forLocal: false)
            outlineView.menu = NSMenu()
            outlineView.menu?.delegate = self
        }

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true

        browser.outline = self
        reload(browser.shownRoot)
    }

    var isRenaming: Bool {
        guard let editor = outlineView.window?.firstResponder as? NSTextView else { return false }
        return editor.isFieldEditor && editor.isDescendant(of: outlineView)
    }

    private func node(_ item: Any?) -> FileNode {
        item as? FileNode ?? browser.shownRoot
    }

    func reload(_ folder: FileNode) {
        let selection = browser.selection
        outlineView.tableColumn(withIdentifier: Column.location.identifier)?.isHidden = browser.results == nil
        outlineView.tableColumn(withIdentifier: Column.modified.identifier)?.isHidden = browser.results != nil
        outlineView.reloadItem(folder === browser.shownRoot ? nil : folder, reloadChildren: true)
        expandSavedFolders(in: folder)
        // 行の番号のまま選び直すと、消えたファイルの代わりに、次のファイルが選ばれてしまう
        let rows = selection.map { outlineView.row(forItem: $0) }.filter { $0 >= 0 }
        outlineView.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        browser.select(selectedNodes)
    }

    private var selectedNodes: [FileNode] {
        outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? FileNode }
    }

    private func expandSavedFolders(in folder: FileNode) {
        for child in folder.children ?? [] where child.isExpanded {
            outlineView.expandItem(child)
            expandSavedFolders(in: child)
        }
    }

    /// 見えるところまで開いて選び、名前を入力できるようにする。
    func beginRenaming(_ node: FileNode) {
        for folder in node.ancestors.reversed() where folder !== browser.shownRoot {
            outlineView.expandItem(folder)
        }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
        // 作ったばかりのフォルダの行は、まだ画面に並んでいないことがあり、そのままでは入力を始められない
        outlineView.layoutSubtreeIfNeeded()
        outlineView.editColumn(0, row: row, with: nil, select: true)
        if !node.item.isFolder {
            // 拡張子は残すことが多いので、選ばない
            let stem = (node.item.name as NSString).deletingPathExtension as NSString
            outlineView.window?.fieldEditor(false, for: nil)?.selectedRange = NSRange(location: 0, length: stem.length)
        }
    }

    /// フォルダは開くか閉じ、曲や動画は再生する。
    @objc private func openClickedItem() {
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? FileNode else { return }
        if !node.item.isFolder {
            browser.play(node.item)
        } else if outlineView.isItemExpanded(node) {
            outlineView.collapseItem(node)
        } else {
            outlineView.expandItem(node)
        }
    }
}

// MARK: - 中身

extension FileOutlineController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        node(item).children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        node(item).children![index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        node(item).item.isFolder
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let column = tableColumn.flatMap({ Column(rawValue: $0.identifier.rawValue) }) else { return nil }
        let cell = outlineView.makeView(withIdentifier: column.identifier, owner: nil) as? FileCell
            ?? FileCell(identifier: column.identifier, showsIcon: column == .name)
        let item = node(item).item
        switch column {
        case .name:
            cell.label.stringValue = item.name
            cell.label.isEditable = !isPicker
            cell.label.delegate = self
            let type: UTType = item.isFolder ? .folder : UTType(filenameExtension: item.url.pathExtension) ?? .data
            cell.imageView?.image = NSWorkspace.shared.icon(for: type)
        case .location:
            cell.label.stringValue = browser.location(of: item)
            cell.label.textColor = .secondaryLabelColor
        case .modified:
            cell.label.stringValue = item.modified.formatted(date: .numeric, time: .shortened)
            cell.label.textColor = .secondaryLabelColor
        case .size:
            cell.label.stringValue = item.isFolder ? "--" : item.size.formatted(.byteCount(style: .file))
            cell.label.textColor = .secondaryLabelColor
        }
        return cell
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? FileNode else { return }
        node.isExpanded = true
        if node.children == nil {
            Task { await browser.load(node) }
        }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        (notification.userInfo?["NSObject"] as? FileNode)?.isExpanded = false
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        browser.select(selectedNodes)
    }
}

// MARK: - ドラッグ＆ドロップ

extension FileOutlineController {
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        node(item).item.url as NSURL
    }

    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
        proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        // 見つかったものの並びには、入れるフォルダがない
        guard browser.results == nil else { return [] }
        var folder = node(item)
        if !folder.item.isFolder {
            folder = folder.parent ?? browser.root
        }
        let urls = draggedURLs(info)
        let operation = browser.dropOperation(for: urls, into: folder)
        // どのフォルダにも重ねずに落とすと Music か Videos に入るので、そこを目立たせる
        if operation == .copy, folder === browser.root, let destination = browser.defaultFolder(for: urls) {
            folder = destination
        }
        outlineView.setDropItem(folder === browser.root ? nil : folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return operation
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        let folder = node(item)
        let urls = draggedURLs(info)
        switch browser.dropOperation(for: urls, into: folder) {
        case .move: browser.move(urls, into: folder)
        case .copy where folder === browser.root: browser.add(urls)
        case .copy: browser.add(urls, into: folder.item.url)
        default: return false
        }
        return true
    }

    private func draggedURLs(_ info: any NSDraggingInfo) -> [URL] {
        if let dragged, dragged.session == info.draggingSequenceNumber { return dragged.urls }
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let urls = objects as? [URL] ?? []
        dragged = (info.draggingSequenceNumber, urls)
        return urls
    }
}

// MARK: - 名前の変更

extension FileOutlineController: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            // 入力欄が選ばれたままだと、入力中とみなして、一覧の読み込みが止まったままになる
            outlineView.window?.makeFirstResponder(outlineView)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            guard let node = node(showing: control) else { return false }
            control.abortEditing()
            outlineView.window?.makeFirstResponder(outlineView)
            browser.rename(node, to: node.item.name)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let label = notification.object as? NSTextField, let node = node(showing: label) else { return }
        browser.rename(node, to: label.stringValue)
    }

    private func node(showing label: NSControl) -> FileNode? {
        outlineView.item(atRow: outlineView.row(for: label)) as? FileNode
    }
}

// MARK: - 右クリックのメニュー

extension FileOutlineController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = outlineView.item(atRow: outlineView.clickedRow) as? FileNode
        if let clicked {
            // 選んでいないものを右クリックしたら、それだけを操作する
            let nodes = outlineView.isRowSelected(outlineView.clickedRow) ? browser.selection : [clicked]
            if nodes.count == 1,
               clicked.item.isFolder || SongOrder.isSong(clicked.item) || VideoFile.isVideo(clicked.item.url)
            {
                menu.addItem("再生") { [browser] in browser.play(clicked.item) }
                menu.addItem(.separator())
            }
            for target in copyTargets {
                menu.addItem(target.title) { [browser] in
                    target.browser.mirror(nodes.map(\.item.url), from: browser.place)
                }
            }
            let hasSongs = nodes.contains { $0.item.isFolder || Playlist.isSong($0.item.url) }
            for target in playlistTargets where hasSongs {
                menu.addItem(withTitle: target.title, action: nil, keyEquivalent: "").submenu = playlistMenu(for: target, adding: nodes)
            }
            if nodes.contains(where: { $0.item.isFolder || SongFile.canEdit($0.item.url) }) {
                menu.addItem("情報を編集…") { [browser] in browser.beginEditing(nodes.map(\.item)) }
            }
            if hasSongs {
                menu.addItem("歌詞を探す") { [browser] in browser.findLyrics(in: nodes.map(\.item)) }
            }
            if nodes.count == 1 {
                menu.addItem("名前を変更") { [weak self] in self?.beginRenaming(clicked) }
            }
            menu.addItem("Finder で表示") {
                NSWorkspace.shared.activateFileViewerSelecting(nodes.map(\.item.url))
            }
            menu.addItem(.separator())
            menu.addItem("削除…") { [browser] in browser.delete(nodes) }
        }
        guard browser.results == nil else { return }
        if clicked != nil { menu.addItem(.separator()) }
        let folder = clicked.map { $0.item.isFolder ? $0 : $0.parent ?? browser.root } ?? browser.root
        menu.addItem("新規フォルダ") { [browser] in browser.createFolder(in: folder) }
    }

    private func playlistMenu(for target: PlaylistTarget, adding nodes: [FileNode]) -> NSMenu {
        let urls = nodes.map(\.item.url)
        let add = { [browser] (id: Playlist.ID) in target.playlists.add(urls, from: browser.place, to: id) }
        let menu = NSMenu()
        for playlist in target.playlists.playlists {
            menu.addItem(playlist.name) { add(playlist.id) }
        }
        menu.addItem(.separator())
        menu.addItem("新規プレイリスト…") { target.create(then: add) }
        return menu
    }
}

private extension NSMenu {
    func addItem(_ title: String, handler: @escaping () -> Void) {
        let action = MenuAction(handler: handler)
        let item = addItem(withTitle: title, action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = action
        // target は弱い参照なので、ここで持っておく
        item.representedObject = action
    }
}

private final class MenuAction: NSObject {
    private let handler: () -> Void

    init(handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run() { handler() }
}

// MARK: - 部品

final class FileOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?
    var onSpace: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let hasModifiers = !event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        switch event.charactersIgnoringModifiers {
        case "\r" where !hasModifiers: onReturn?()
        case " " where !hasModifiers: onSpace?()
        default: super.keyDown(with: event)
        }
    }
}

private final class FileCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, showsIcon: Bool) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label

        var start = leadingAnchor
        if showsIcon {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            addSubview(icon)
            imageView = icon
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 18),
            ])
            start = icon.trailingAnchor
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: start, constant: showsIcon ? 6 : 0),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
