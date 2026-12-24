import SwiftUI

nonisolated enum SidebarItem: Hashable {
    case device(URL)
    case noDevice
    case library
    case playlists
    case downloads
}

struct ContentView: View {
    let app: AppModel

    @State var selection: SidebarItem? = .library

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } detail: {
            // `safeAreaInset` だと、情報欄のある画面に重なって、下のボタンや一覧の終わりが隠れる
            VStack(spacing: 0) {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                WorkStatusBar(queues: app.queues)
                PlayerBar(player: app.player, toggle: shownBrowser.togglePlayback)
            }
            // 中身に任せると、長い文が出たときなどに、ウインドウがひとりでに画面より大きくなる
            .frame(minWidth: 520, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        }
        .onChange(of: app.devices.devices.map(\.id)) { _, connected in
            switch selection {
            case .noDevice:
                if let first = connected.first { selection = .device(first) }
            case .device(let id) where !connected.contains(id):
                selection = .noDevice
            default:
                break
            }
        }
    }

    /// 何も流していないときに、再生ボタンで流す場所。
    private var shownBrowser: FileBrowser {
        app.devices.devices.first { selection == .device($0.id) }?.browser ?? app.library.browser
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("iPod") {
                ForEach(app.devices.devices) { device in
                    Label(device.info.name, systemImage: "ipod")
                        .badge(device.info.rockbox == nil ? Text(Image(systemName: "lock")) : nil)
                        .dropDestination(for: URL.self) { urls, _ in app.receive(urls, in: device.browser) }
                        .tag(SidebarItem.device(device.id))
                }
                if app.devices.devices.isEmpty {
                    Label("つながっていません", systemImage: "ipod")
                        .foregroundStyle(.secondary)
                        .tag(SidebarItem.noDevice)
                }
            }
            Section("Mac") {
                Label("ライブラリ", systemImage: "music.note")
                    .dropDestination(for: URL.self) { urls, _ in app.receive(urls, in: app.library.browser) }
                    .tag(SidebarItem.library)
                Label("プレイリスト", systemImage: "music.note.list")
                    .tag(SidebarItem.playlists)
                Label("ダウンロード", systemImage: "arrow.down.circle")
                    .dropDestination(for: URL.self) { links, _ in
                        app.downloads.add(links)
                        selection = .downloads
                    }
                    .tag(SidebarItem.downloads)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .device(let id):
            if let device = app.devices.devices.first(where: { $0.id == id }) {
                DeviceView(device: device, app: app)
                    .id(id)
            }
        case .library:
            FileBrowserView(browser: app.library.browser, copyTargets: app.copyTargets(from: app.library.browser)) {}
                .id(app.library.folder)
                .navigationTitle("ライブラリ")
        case .playlists:
            unfinished("プレイリスト", symbolName: "music.note.list")
        case .downloads:
            DownloadsView(downloads: app.downloads, copyTargets: app.copyTargets(from: app.library.browser))
        case .noDevice, nil:
            ContentUnavailableView(
                "iPod がつながっていません",
                systemImage: "ipod",
                description: Text("Rockbox を入れた iPod を USB でつなぐと、ここに中身が出ます。")
            )
            .navigationTitle("iPod")
        }
    }

    // TODO: 仕様書の Phase に沿って、それぞれの画面に置き換える
    private func unfinished(_ title: String, symbolName: String) -> some View {
        ContentUnavailableView(title, systemImage: symbolName, description: Text("この画面はこれから作ります。"))
            .navigationTitle(title)
    }
}
