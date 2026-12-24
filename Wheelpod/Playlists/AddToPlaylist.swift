import SwiftUI

/// 曲を足せるプレイリストのある、iPod 1台。
struct PlaylistTarget: Identifiable {
    /// メニューの題名。
    let title: String
    let playlists: PlaylistLibrary

    var id: URL { playlists.place.root }

    /// 新しく作ったプレイリストに、`add` で曲を足す。
    func create(then add: @escaping (Playlist.ID) -> Void) {
        Task {
            if let id = await playlists.create() { add(id) }
        }
    }
}

/// 「プレイリストに追加」のメニュー。
struct AddToPlaylistMenu: View {
    let targets: [PlaylistTarget]
    let add: (PlaylistLibrary, Playlist.ID) -> Void

    var body: some View {
        ForEach(targets) { target in
            Menu(target.title, systemImage: "text.badge.plus") {
                ForEach(target.playlists.playlists) { playlist in
                    Button(playlist.name) { add(target.playlists, playlist.id) }
                }
                Divider()
                Button("新規プレイリスト…") { target.create { add(target.playlists, $0) } }
            }
        }
    }
}

/// iPod の中から、プレイリストに足す曲を選ぶ画面。
struct SongPicker: View {
    let playlistName: String
    @State var browser: FileBrowser
    let add: ([URL]) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("「\(playlistName)」に追加する曲")
                .font(.headline)
            FileOutline(browser: browser, isPicker: true)
                .border(.separator)
            HStack {
                Text("⌘ キーを押しながらクリックすると、いくつも選べます。フォルダを選ぶと、中の曲を全部追加します。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("追加") {
                    add(browser.selection.map(\.item.url))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(browser.selection.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 640, height: 480)
        .task { await browser.refresh() }
    }
}
