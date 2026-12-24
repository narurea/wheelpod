import SwiftUI
import Testing

/// `AppModel` が使う、更新の仕組みの代わり。
final class AppUpdater {
    init(waitingFor queues: [WorkQueue]) {}
}

/// 本物のウインドウで、中身が隠れないことと、選んだ曲の情報が出ることを確かめる。ウインドウは画面に出さない。
@Suite(.serialized, .timeLimit(.minutes(1)))
final class WindowTests {
    nonisolated enum Screen: CaseIterable {
        case device, lockedDevice, noDevice, library, playlists, downloads

        var hasInfoPanel: Bool { [.device, .library, .downloads].contains(self) }
    }

    private let folder = URL.temporaryDirectory.appending(component: "WheelpodTests-\(UUID().uuidString)")

    init() throws {
        _ = NSApplication.shared
        for path in ["iPod/Music", "Library/Music"] {
            try FileManager.default.createDirectory(at: folder.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    @Test(arguments: Screen.allCases)
    func 作業の結果がたまっても_中身が隠れない(_ screen: Screen) async throws {
        let app = try await makeApp(for: screen)
        let window = try await openWindow(for: screen, of: app)
        defer { window.close() }
        let size = window.frame.size
        // 情報欄のある画面では、中身と情報欄の分割。上端から始まらないと、タイトルバーの背景が一覧に重なる
        let pane = try #require(splitViews(in: window).last)
        let paneHeight = pane.frame.height
        #expect(pane.convert(pane.bounds, to: nil).maxY == window.contentView?.frame.height)

        // 長い文が出ても、ひとりでに大きくならず、下の欄が中身に重ならない
        showWork(in: app)
        try await settle(window)
        #expect(window.frame.size == size)
        #expect(partsOutside(window) == [])
        if screen.hasInfoPanel { #expect(pane.frame.height < paneHeight) }

        // いちばん小さくする。14 インチの MacBook Pro で、画面の左右に並べられる
        try await resize(window, to: window.contentMinSize)
        #expect(window.frame.width <= 744)
        #expect(partsOutside(window) == [])

        // 左右の欄を広げてから、もう一度小さくする
        try await resize(window, to: NSSize(width: 1500, height: 860))
        for (index, split) in splitViews(in: window).enumerated() {
            split.setPosition(index == 0 ? 400 : split.frame.width - 400, ofDividerAt: 0)
        }
        try await settle(window)
        try await resize(window, to: window.contentMinSize)
        #expect(partsOutside(window) == [])

        for queue in app.queues { await queue.cancelAll() }
    }

    @Test(arguments: [Screen.device, .library])
    func 曲を選ぶと_情報が出る(_ screen: Screen) async throws {
        for place in ["iPod", "Library"] {
            try TestServer.tone.write(to: folder.appending(path: "\(place)/音.wav"))
        }
        let window = try await openWindow(for: screen, of: makeApp(for: screen))
        defer { window.close() }
        let list = try #require(views(in: window.contentView).lazy.compactMap { $0 as? FileOutlineView }.first)
        let panel = try #require(splitViews(in: window).last?.arrangedSubviews.last)
        // 情報は、スクロールできる欄に出る
        var showsInfo: Bool { views(in: panel).contains { $0 is NSScrollView } }
        #expect(!showsInfo)

        for _ in 0..<25 where list.numberOfRows < 2 { try await settle(window) }
        let song = try #require((0..<list.numberOfRows).first { (list.item(atRow: $0) as? FileNode)?.item.name == "音.wav" })
        list.selectRowIndexes([song], byExtendingSelection: false)
        for _ in 0..<25 where !showsInfo { try await settle(window) }
        #expect(showsInfo)

        list.selectRowIndexes([], byExtendingSelection: false)
        try await settle(window)
        #expect(!showsInfo)
    }

    @Test(arguments: [Screen.device, .library])
    func 検索してまとめて選んでも_中身が隠れない(_ screen: Screen) async throws {
        for place in ["iPod", "Library"] {
            for number in 1...3 { try TestServer.tone.write(to: folder.appending(path: "\(place)/Music/音 \(number).wav")) }
        }
        let app = try await makeApp(for: screen)
        let window = try await openWindow(for: screen, of: app)
        defer { window.close() }
        try await resize(window, to: window.contentMinSize)
        let list = try #require(views(in: window.contentView).lazy.compactMap { $0 as? FileOutlineView }.first)
        let browser = screen == .device ? app.devices.devices[0].browser : app.library.browser
        browser.query = "音"
        for _ in 0..<25 where list.numberOfRows < 3 || browser.isSearching { try await settle(window) }
        #expect(list.numberOfRows == 3)
        list.selectAll(nil)
        try await settle(window)
        #expect(browser.selection.count == 3)
        #expect(partsOutside(window) == [])
    }

    // MARK: - 道具

    private func makeApp(for screen: Screen) async throws -> AppModel {
        if screen == .playlists {
            let playlists = folder.appending(path: "iPod/Playlists")
            try FileManager.default.createDirectory(at: playlists, withIntermediateDirectories: true)
            let songs = (1...50).map { "/Music/とても長い名前のアーティスト/とても長い名前のアルバム/\($0) とても長い名前の曲.mp3\n" }
            try Data(songs.joined().utf8).write(to: playlists.appending(component: "とても長い名前のプレイリスト.m3u8"))
        }
        let device = Device(
            url: folder.appending(component: "iPod", directoryHint: .isDirectory), name: "IPOD",
            rockbox: screen == .lockedDevice ? nil : Rockbox(info: "Target: ipodvideo\nVersion: 4.0"),
            capacity: 79_000_000_000, available: 31_000_000_000
        )
        let devices = screen == .noDevice ? [] : [device]
        let app = AppModel(libraryFolder: folder.appending(component: "Library"), findDevices: { devices })
        while app.devices.devices.count < devices.count { try await Task.sleep(for: .milliseconds(10)) }
        for name in ["とても長い名前の曲とても長い名前の曲とても長い名前の曲", "曲"] {
            let json = #"{"id": "\#(name)", "title": "だれか - \#(name)", "webpage_url": "https://example.com/"}"#
            app.downloads.selection = [app.downloads.insert(try #require(VideoInfo(json: Data(json.utf8)))).id]
        }
        return app
    }

    private func openWindow(for screen: Screen, of app: AppModel) async throws -> NSWindow {
        let view = ContentView(app: app, selection: item(for: screen))
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        try await resize(window, to: NSSize(width: 1000, height: 640))
        return window
    }

    private func item(for screen: Screen) -> SidebarItem {
        switch screen {
        case .device, .lockedDevice: .device(folder.appending(component: "iPod", directoryHint: .isDirectory))
        case .noDevice: .noDevice
        case .library: .library
        case .playlists: .playlists(folder.appending(component: "iPod", directoryHint: .isDirectory))
        case .downloads: .downloads
        }
    }

    /// 終わっていない作業と、長い文の結果を、下の欄に出す。
    private func showWork(in app: AppModel) {
        let message = String(repeating: "iPod の「データベース」に出すには、iPod で「更新する」を選んでください。", count: 3)
        for queue in app.queues {
            queue.add("曲をダウンロードしています") { _ in
                try? await Task.sleep(for: .seconds(60))
                return nil
            }
            for _ in 1...5 { queue.show(WorkReport(title: "取り込めません", message: message, isWarning: true)) }
        }
    }

    private func resize(_ window: NSWindow, to size: NSSize) async throws {
        window.setContentSize(size)
        try await settle(window)
    }

    /// SwiftUI が中身を並べ終わるまで待つ。
    private func settle(_ window: NSWindow) async throws {
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
    }

    private func views(in view: NSView?) -> [NSView] {
        (view?.subviews ?? []).flatMap { [$0] + views(in: $0) }
    }

    private func splitViews(in window: NSWindow) -> [NSSplitView] {
        views(in: window.contentView).compactMap { $0 as? NSSplitView }
    }

    /// ウインドウの外にはみ出している、欄や一覧。
    private func partsOutside(_ window: NSWindow) -> [String] {
        guard let content = window.contentView else { return [] }
        let visible = content.bounds.insetBy(dx: -1, dy: -1)
        return views(in: content)
            .filter { $0 is NSSplitView || $0 is NSScrollView }
            .map { (view: $0, frame: content.convert($0.bounds, from: $0)) }
            .filter { !visible.contains($0.frame) }
            .map { "\(type(of: $0.view)) \($0.frame)" }
    }
}
