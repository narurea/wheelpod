import SwiftUI

nonisolated enum SidebarItem: CaseIterable, Identifiable {
    case device
    case library
    case playlists
    case downloads

    var id: Self { self }

    var title: String {
        switch self {
        case .device: "デバイス"
        case .library: "ライブラリ"
        case .playlists: "プレイリスト"
        case .downloads: "ダウンロード"
        }
    }

    var symbolName: String {
        switch self {
        case .device: "ipod"
        case .library: "music.note"
        case .playlists: "music.note.list"
        case .downloads: "arrow.down.circle"
        }
    }
}

struct ContentView: View {
    @State private var selection: SidebarItem? = .device

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.title, systemImage: item.symbolName)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            if let selection {
                // TODO: 仕様書の Phase 1 に沿って、それぞれの画面に置き換える
                ContentUnavailableView(
                    selection.title,
                    systemImage: selection.symbolName,
                    description: Text("この画面はこれから作ります。")
                )
                .navigationTitle(selection.title)
            }
        }
    }
}
