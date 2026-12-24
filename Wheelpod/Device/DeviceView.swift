import SwiftUI

/// つないだ iPod の、ファイルかプレイリストの画面。
struct DeviceView: View {
    let device: ConnectedDevice
    let app: AppModel
    let showsPlaylists: Bool

    var body: some View {
        Group {
            if let rockbox = device.info.rockbox {
                if showsPlaylists {
                    PlaylistsView(playlists: device.playlists) { urls, id, entry in
                        app.add(urls, to: id, before: entry, in: device.playlists)
                    } makePicker: {
                        FileBrowser(place: device.browser.place, work: app.work, player: app.player)
                    }
                } else {
                    FileBrowserView(
                        browser: device.browser, copyTargets: app.copyTargets(from: device.browser),
                        playlistTargets: app.playlistTargets(from: device.browser)
                    ) {
                        DeviceHeader(device: device.info, rockbox: rockbox)
                        Divider()
                    }
                }
            } else {
                accessMessage
            }
        }
        .toolbar {
            ToolbarItem {
                Button("取り出す", systemImage: "eject") { Task { await app.devices.eject(device) } }
                    .help(app.work.isBusy ? "コピーや削除が終わると取り出せます" : "取り出す")
                    .disabled(app.work.isBusy || device.isEjecting)
            }
        }
        .navigationTitle(device.info.name)
    }

    private var accessMessage: some View {
        ContentUnavailableView {
            Label("「\(device.info.name)」を開けません", systemImage: "lock")
        } description: {
            Text("システム設定の「プライバシーとセキュリティ」→「ファイルとフォルダ」で、Wheelpod の「リムーバブルボリューム」をオンにしてください。")
        } actions: {
            Button("システム設定を開く") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
            }
            Button("もう一度読み込む") { app.devices.refresh() }
        }
    }
}

private struct DeviceHeader: View {
    let device: Device
    let rockbox: Rockbox

    var body: some View {
        // 横に入り切らないときは、名前の下に容量を出す
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                name
                Spacer(minLength: 0)
                storage
                    .frame(width: 200)
            }
            VStack(spacing: 12) {
                name
                    .frame(maxWidth: .infinity, alignment: .leading)
                storage
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var name: some View {
        HStack(spacing: 16) {
            Image(systemName: "ipod")
                .font(.system(size: 36, weight: .light))
            VStack(alignment: .leading, spacing: 2) {
                Text(rockbox.modelName)
                    .font(.headline)
                Text("Rockbox \(rockbox.version ?? "（バージョン不明）")")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var storage: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ProgressView(value: Double(device.capacity - device.available), total: Double(max(device.capacity, 1)))
            Text("空き \(size(device.available)) / 全体 \(size(device.capacity))")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
