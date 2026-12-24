import SwiftUI

nonisolated enum SidebarItem: Hashable {
    case device(URL)
    case playlists(URL)
    case noDevice
    case library
    case downloads
}

struct ContentView: View {
    let app: AppModel

    /// iPod がつながっていれば、最初から iPod の画面を出す。
    @State var selection: SidebarItem? = .noDevice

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
                PlayerBar(player: app.player, toggle: togglePlayback)
            }
            // 中身に任せると、長い文が出たときなどに、ウインドウがひとりでに画面より大きくなる
            .frame(minWidth: 520, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        }
        .onChange(of: app.devices.devices.map(\.id), initial: true) { _, connected in
            switch selection {
            case .noDevice:
                if let first = connected.first { selection = .device(first) }
            case .device(let id) where !connected.contains(id), .playlists(let id) where !connected.contains(id):
                selection = .noDevice
            default:
                break
            }
        }
    }

    /// 何も流していないときは、開いている画面の曲を流す。
    private func togglePlayback() {
        switch selection {
        case .device(let id): device(id)?.browser.togglePlayback()
        case .playlists(let id): device(id)?.playlists.togglePlayback()
        default: app.library.browser.togglePlayback()
        }
    }

    private func device(_ id: URL) -> ConnectedDevice? {
        app.devices.devices.first { $0.id == id }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(app.devices.devices) { device in
                Section(device.info.name) {
                    Label("曲とビデオ", systemImage: "ipod")
                        .badge(device.info.rockbox == nil ? Text(Image(systemName: "lock")) : nil)
                        .dropDestination(for: URL.self) { urls, _ in app.receive(urls, in: device.browser) }
                        .tag(SidebarItem.device(device.id))
                    Label("プレイリスト", systemImage: "music.note.list")
                        .tag(SidebarItem.playlists(device.id))
                }
            }
            if app.devices.devices.isEmpty {
                Section("iPod") {
                    Label("つながっていません", systemImage: "ipod")
                        .foregroundStyle(.secondary)
                        .tag(SidebarItem.noDevice)
                }
            }
            Section("Mac") {
                Label("ライブラリ", systemImage: "music.note")
                    .dropDestination(for: URL.self) { urls, _ in app.receive(urls, in: app.library.browser) }
                    .tag(SidebarItem.library)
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
        case .device(let id), .playlists(let id):
            if let device = device(id) {
                DeviceView(device: device, app: app, showsPlaylists: selection == .playlists(id))
                    .id(id)
            }
        case .library:
            FileBrowserView(browser: app.library.browser, copyTargets: copyTargets, playlistTargets: playlistTargets) {}
                .id(app.library.folder)
                .navigationTitle("ライブラリ")
        case .downloads:
            DownloadsView(downloads: app.downloads, copyTargets: copyTargets, playlistTargets: playlistTargets)
        case .noDevice, nil:
            ContentUnavailableView(
                "iPod がつながっていません",
                systemImage: "ipod",
                description: Text("Rockbox を入れた iPod を USB でつなぐと、ここに中身が出ます。")
            )
            .navigationTitle("iPod")
        }
    }

    private var copyTargets: [CopyTarget] { app.copyTargets(from: app.library.browser) }
    private var playlistTargets: [PlaylistTarget] { app.playlistTargets(from: app.library.browser) }
}
