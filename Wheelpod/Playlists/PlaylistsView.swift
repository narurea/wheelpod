import SwiftUI

/// iPod のプレイリストの画面。左で選び、右で曲を並べ替える。
struct PlaylistsView: View {
    @Bindable var playlists: PlaylistLibrary
    /// ほかから落とした曲を、プレイリストに足す。
    let add: ([URL], Playlist.ID, Playlist.Entry.ID?) -> Void
    let makePicker: () -> FileBrowser

    @State private var isPickingSongs = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItemGroup {
                    Button("新規プレイリスト", systemImage: "plus") { Task { await playlists.create() } }
                        .help("新規プレイリスト")
                    Button("プレイリストを削除", systemImage: "trash", action: deleteShown)
                        .help("プレイリストを削除")
                        .disabled(playlists.shown == nil)
                }
            }
            .sheet(isPresented: $isPickingSongs) {
                if let shown = playlists.shown {
                    SongPicker(playlistName: shown.name, browser: makePicker()) { urls in
                        playlists.add(urls, from: playlists.place, to: shown.id)
                    }
                }
            }
            .task { playlists.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                playlists.refresh()
            }
    }

    private func deleteShown() {
        guard let id = playlists.shownID else { return }
        Task { await playlists.delete(id) }
    }

    @ViewBuilder private var content: some View {
        if let problem = playlists.problem {
            ContentUnavailableView {
                Label("開けませんでした", systemImage: "exclamationmark.triangle")
            } description: {
                Text(problem)
            } actions: {
                Button("もう一度読み込む") { playlists.refresh() }
            }
        } else if !playlists.isLoaded {
            ProgressView()
        } else if playlists.playlists.isEmpty {
            ContentUnavailableView {
                Label("プレイリストはまだありません", systemImage: "music.note.list")
            } description: {
                Text("作ったプレイリストは、iPod の「プレイリスト」に出ます。")
            } actions: {
                Button("新規プレイリスト…") { Task { await playlists.create() } }
            }
        } else {
            HStack(spacing: 0) {
                list
                    .frame(width: 180)
                Divider()
                if let shown = playlists.shown {
                    VStack(spacing: 0) {
                        header(of: shown)
                        Divider()
                        songs(of: shown)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - プレイリストの一覧

    private var list: some View {
        List(selection: $playlists.shownID) {
            ForEach(playlists.playlists) { playlist in
                Label(playlist.name, systemImage: "music.note.list")
                    .lineLimit(1)
                    .dropDestination(for: URL.self) { urls, _ in add(urls, playlist.id, nil) }
            }
        }
        .contextMenu(forSelectionType: Playlist.ID.self) { ids in
            if let id = ids.first {
                Button("再生") { playlists.play(id) }
                Divider()
                Button("名前を変更…") { Task { await playlists.rename(id) } }
                Button("削除…") { Task { await playlists.delete(id) } }
            } else {
                Button("新規プレイリスト…") { Task { await playlists.create() } }
            }
        } primaryAction: { ids in
            if let id = ids.first { playlists.play(id) }
        }
        .onDeleteCommand(perform: deleteShown)
    }

    // MARK: - 曲

    private func header(of playlist: Playlist) -> some View {
        let missing = Set(playlist.entries.filter(\.isMissing).map(\.id))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(.headline)
                    Text("\(playlist.entries.count) 曲")
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Button("再生", systemImage: "play.fill") { playlists.play(playlist.id) }
                    .disabled(playlist.entries.isEmpty)
                Button("曲を追加…", systemImage: "plus") { isPickingSongs = true }
            }
            if !missing.isEmpty {
                HStack {
                    Label("\(missing.count) 曲が見つかりません", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Button("一覧から外す") { playlists.remove(missing, from: playlist.id) }
                }
                .font(.callout)
            }
        }
        .padding(12)
    }

    private func songs(of playlist: Playlist) -> some View {
        List(selection: $playlists.selection) {
            ForEach(Array(playlist.entries.enumerated()), id: \.element.id) { index, entry in
                PlaylistRow(
                    number: index + 1, entry: entry, folders: folders(of: entry), isPlaying: playlists.isPlaying(entry)
                )
            }
            .onMove { offsets, destination in playlists.move(offsets, to: destination, in: playlist.id) }
            .dropDestination(for: URL.self) { urls, index in
                add(urls, playlist.id, playlist.entries.indices.contains(index) ? playlist.entries[index].id : nil)
            }
        }
        .contextMenu(forSelectionType: Playlist.Entry.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                Button("ここから再生") { playlists.play(playlist.id, from: id) }
                Divider()
            }
            if !ids.isEmpty {
                Button("プレイリストから外す") { playlists.remove(ids, from: playlist.id) }
            }
        } primaryAction: { ids in
            if let id = ids.first { playlists.play(playlist.id, from: id) }
        }
        .onDeleteCommand { playlists.remove(playlists.selection, from: playlist.id) }
        .onKeyPress(.space) {
            playlists.togglePlayback()
            return .handled
        }
        // 別のプレイリストを開いたときは、最初の曲から見せる
        .id(playlist.id)
        .overlay {
            if playlist.entries.isEmpty {
                ContentUnavailableView(
                    "まだ曲がありません",
                    systemImage: "music.note",
                    description: Text("上の「曲を追加」で、iPod の曲を選べます。\nFinder から曲をドラッグすることもできます。")
                )
                // 一覧が、ドラッグしたものを受け取れるようにする
                .allowsHitTesting(false)
            }
        }
    }

    /// 曲の入っているフォルダ。アーティストとアルバムのことが多い。
    private func folders(of entry: Playlist.Entry) -> [String] {
        let folders = (playlists.place.components(of: entry.file) ?? []).dropLast()
        return Array(folders.first?.caseInsensitiveCompare("Music") == .orderedSame ? folders.dropFirst() : folders)
    }
}

private struct PlaylistRow: View {
    let number: Int
    let entry: Playlist.Entry
    let folders: [String]
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .foregroundStyle(.tint)
                } else {
                    Text("\(number)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(width: 32, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text((FileItem.name(of: entry.file) as NSString).deletingPathExtension)
                Text(entry.isMissing ? "曲のファイルが見つかりません" : folders.joined(separator: " — "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if entry.isMissing {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .help(entry.file.path)
    }
}
