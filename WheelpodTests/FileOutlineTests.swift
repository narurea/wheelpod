import AppKit
import Observation
import Testing

/// 本物の `NSOutlineView` で、一覧の動きを確かめる。ウインドウは画面に出さない。
@Suite(.serialized)
final class FileOutlineTests {
    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")
    private let work = WorkQueue()
    private let player = Player()
    private let library: FileBrowser
    private let device: FileBrowser
    private let controller: FileOutlineController
    private let window: NSWindow

    private var outline: NSOutlineView { controller.outlineView }

    init() async throws {
        _ = NSApplication.shared
        library = FileBrowser(place: Place(kind: .library, root: folder.appending(component: "Library")), work: work, player: player)
        device = FileBrowser(place: Place(kind: .device, root: folder.appending(component: "iPod")), work: work, player: player)
        controller = FileOutlineController(browser: library)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .titled, backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = controller.scrollView

        for path in ["Library/Music/Artist/01 朝.mp3", "Library/Music/Artist/02 夜.mp3", "Library/Music/Other/a.mp3"] {
            try write(path)
        }
        try FileManager.default.createDirectory(at: device.place.root, withIntermediateDirectories: true)
        await library.refresh()
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func 開いたフォルダの中身が_読み込んだあとに出る() async throws {
        #expect(names == ["Music"])
        try await open("Music", "Artist")
        #expect(names == ["Music", "Artist", "01 朝.mp3", "02 夜.mp3", "Other"])

        // 閉じたフォルダの中身は、読み込み直すときに捨てる
        outline.collapseItem(try node("Artist"))
        await library.refresh()
        #expect(names == ["Music", "Artist", "Other"])
        try await open("Artist")
        #expect(names == ["Music", "Artist", "01 朝.mp3", "02 夜.mp3", "Other"])
    }

    @Test func 読み込み直しても_同じファイルを選んでいる() async throws {
        try await open("Music", "Artist")
        outline.selectRowIndexes([try row("02 夜.mp3")], byExtendingSelection: false)
        #expect(library.selection.map(\.item.name) == ["02 夜.mp3"])

        try write("Library/Music/Artist/00 増えた曲.mp3")
        await library.refresh()
        #expect(names == ["Music", "Artist", "00 増えた曲.mp3", "01 朝.mp3", "02 夜.mp3", "Other"])
        #expect(outline.selectedRow == 4)

        try FileManager.default.removeItem(at: folder.appending(path: "Library/Music/Artist/02 夜.mp3"))
        await library.refresh()
        #expect(outline.selectedRowIndexes.isEmpty)
        #expect(library.selection.isEmpty)
    }

    @Test func 名前を入力してReturnを押すと変わる() async throws {
        try await open("Music", "Artist")
        controller.beginRenaming(try node("01 朝.mp3"))
        let editor = try #require(window.firstResponder as? NSTextView)
        // 拡張子は選ばない
        #expect(editor.selectedRange() == NSRange(location: 0, length: 4))
        editor.insertText("昼?", replacementRange: editor.selectedRange())

        // 入力の途中で読み込み直しても、入力は消えない
        await library.refresh()
        #expect(controller.isRenaming)
        #expect(editor.string == "昼?.mp3")

        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(window.firstResponder === outline)
        try await wait { self.names.contains("昼？.mp3") }
        #expect(exists("Library/Music/Artist/昼？.mp3"))
        #expect(!exists("Library/Music/Artist/01 朝.mp3"))
    }

    @Test func 選んだまま名前を変えると_情報欄に伝わる() async throws {
        try write("Library/朝.mp3")
        await library.refresh()
        let song = try node("朝.mp3")
        outline.selectRowIndexes([try row("朝.mp3")], byExtendingSelection: false)
        try await confirmation { change in
            withObservationTracking { _ = library.selection.first?.item } onChange: { change() }
            library.rename(song, to: "昼.mp3")
            try await wait { self.names.contains("昼.mp3") }
        }
        #expect(library.selection.map(\.item.name) == ["昼.mp3"])
    }

    @Test func 作ったフォルダに_すぐ名前を付けられる() async throws {
        try await open("Music")
        library.createFolder(in: try node("Music"))
        try await wait { self.controller.isRenaming }
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.selectedRange() == NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertText("Album", replacementRange: editor.selectedRange())

        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await wait { self.names == ["Music", "Album", "Artist", "Other"] }
        #expect(exists("Library/Music/Album"))
    }

    @Test func 名前の入力は_Escで取り消せる() async throws {
        try await open("Music", "Artist")
        outline.selectRowIndexes([try row("01 朝.mp3")], byExtendingSelection: false)
        let returnKey = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        outline.keyDown(with: returnKey)
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("まちがい", replacementRange: editor.selectedRange())

        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(window.firstResponder === outline)
        #expect(names.contains("01 朝.mp3"))
        await library.refresh()
        #expect(names == ["Music", "Artist", "01 朝.mp3", "02 夜.mp3", "Other"])
    }

    @Test func 右クリックのメニューからコピーできる() async throws {
        controller.copyTargets = [CopyTarget(title: "iPod にコピー", browser: device)]
        let playlists = PlaylistLibrary(browser: device, work: work, player: player)
        #expect(await playlists.create(named: "通学用") != nil)
        controller.playlistTargets = [PlaylistTarget(title: "プレイリストに追加", playlists: playlists)]
        try await open("Music")
        let point = NSPoint(x: 60, y: outline.rect(ofRow: try row("Other")).midY)
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: outline.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try #require(outline.menu(for: click))
        controller.menuNeedsUpdate(menu)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "再生", "iPod にコピー", "プレイリストに追加", "情報を編集…", "歌詞を探す", "名前を変更", "Finder で表示", "削除…", "新規フォルダ",
        ])

        let item = try #require(menu.items.first { $0.title == "iPod にコピー" })
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        try await wait { !self.work.isBusy && self.exists("iPod/Music/Other/a.mp3") }
        #expect(!exists("iPod/Music/Artist"))

        let submenu = try #require(menu.items.first { $0.title == "プレイリストに追加" }?.submenu)
        #expect(submenu.items.filter { !$0.isSeparatorItem }.map(\.title) == ["通学用", "新規プレイリスト…"])
        NSApp.sendAction(try #require(submenu.items[0].action), to: submenu.items[0].target, from: submenu.items[0])
        try await wait { playlists.shown?.entries.count == 1 }
        await playlists.finish()
    }

    @Test func 検索している間は_見つかった曲だけを出す() async throws {
        try await open("Music", "Artist")
        let titles = { self.outline.tableColumns.filter { !$0.isHidden }.map(\.title) }
        #expect(titles() == ["名前", "変更日", "サイズ"])

        library.query = "artist 夜"
        try await wait { !self.library.isSearching }
        #expect(names == ["02 夜.mp3"])
        #expect(titles() == ["名前", "場所", "サイズ"])
        let place = outline.view(atColumn: 1, row: 0, makeIfNecessary: true) as? NSTableCellView
        #expect(place?.textField?.stringValue == "Artist")
        outline.selectAll(nil)
        #expect(library.selection.map(\.item.name) == ["02 夜.mp3"])

        // 見つかった曲の名前も変えられる。名前が合わなくなったら、出なくなる
        library.rename(library.selection[0], to: "02 昼.mp3")
        try await wait { self.exists("Library/Music/Artist/02 昼.mp3") && self.names.isEmpty }
        #expect(library.selection.isEmpty)

        // やめると、開いていたフォルダも元のまま出る
        library.query = ""
        #expect(names == ["Music", "Artist", "01 朝.mp3", "02 昼.mp3", "Other"])
        #expect(titles() == ["名前", "変更日", "サイズ"])
    }

    @Test func スペースキーで_選んだ曲を再生する() async throws {
        try await open("Music", "Artist")
        outline.selectRowIndexes([try row("02 夜.mp3")], byExtendingSelection: false)
        outline.keyDown(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        )))
        #expect(player.song?.name == "02 夜.mp3")

        // フォルダなら、最初の曲から
        library.play(try node("Other").item)
        try await wait { self.player.song?.name == "a.mp3" }
    }

    // MARK: - 道具

    private func write(_ path: String) throws {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: path).path)
    }

    /// 画面に出ている名前。上から順に並ぶ。
    private var names: [String] {
        outline.layoutSubtreeIfNeeded()
        return (0..<outline.numberOfRows).compactMap { row in
            (outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
        }
    }

    private func row(_ name: String) throws -> Int {
        try #require(names.firstIndex(of: name))
    }

    private func node(_ name: String) throws -> FileNode {
        try #require(outline.item(atRow: try row(name)) as? FileNode)
    }

    /// 順にフォルダを開き、中身が出るまで待つ。
    private func open(_ folders: String...) async throws {
        for name in folders {
            let count = outline.numberOfRows
            outline.expandItem(try node(name))
            try await wait { self.outline.numberOfRows > count }
        }
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }
}
