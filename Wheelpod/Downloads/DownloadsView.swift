import SwiftUI

/// リンクから曲や動画を取り込む画面。
struct DownloadsView: View {
    @Bindable var downloads: DownloadList
    let copyTargets: [CopyTarget]
    let playlistTargets: [PlaylistTarget]

    @State private var linkText = ""
    @FocusState private var isLinkFocused: Bool
    @AppStorage(InfoPanelSetting.key) private var showsInfo = true

    private var selectedItems: [DownloadItem] { items(downloads.selection) }

    private var readyItems: [DownloadItem] {
        downloads.items.filter { if case .ready = $0.state { true } else { false } }
    }

    private var finishedItems: [DownloadItem] {
        downloads.items.filter { $0.finished != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            linkField
            Divider()
            list
            Divider()
            actionBar
        }
        .dropDestination(for: URL.self) { links, _ in downloads.add(links) }
        .toolbar {
            ToolbarItem {
                CopyButton(targets: copyTargets, isDisabled: !selectedItems.contains { $0.finished != nil }) { browser in
                    downloads.copy(selectedItems, to: browser)
                }
            }
        }
        .infoPanel {
            TagEditor(items: selectedItems, downloads: downloads)
                // 選び直したときに、入力の途中の文字が次の曲に入らないようにする
                .id(downloads.selection)
        }
        .navigationTitle("ダウンロード")
    }

    // MARK: - 上のリンクの欄

    private var linkField: some View {
        HStack {
            TextField("YouTube や Spotify などのリンクを貼り付け", text: $linkText)
                .textFieldStyle(.roundedBorder)
                .focused($isLinkFocused)
                .onSubmit(addLinks)
            Button("追加", action: addLinks)
                .disabled(DownloadList.links(in: linkText).isEmpty)
        }
        .padding(12)
        .defaultFocus($isLinkFocused, true)
    }

    private func addLinks() {
        let links = DownloadList.links(in: linkText)
        guard !links.isEmpty else { return }
        downloads.add(links)
        linkText = ""
    }

    // MARK: - 曲の一覧

    private var list: some View {
        ScrollViewReader { scroll in
            List(selection: $downloads.selection) {
                ForEach(downloads.items) { item in
                    DownloadRow(item: item, format: item.finished?.format ?? downloads.format) { downloads.start([item]) } check: {
                        downloads.selection = [item.id]
                        showsInfo = true
                    }
                }
                ForEach(downloads.lookups) { lookup in
                    LookupRow(lookup: lookup) { downloads.cancel(lookup) }
                        .selectionDisabled()
                }
            }
            .contextMenu(forSelectionType: DownloadItem.ID.self) { ids in menu(for: items(ids)) }
            .onDeleteCommand { downloads.remove(selectedItems) }
            .onChange(of: downloads.lookups.last?.id) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .overlay {
            if downloads.items.isEmpty, downloads.lookups.isEmpty {
                ContentUnavailableView(
                    "リンクから曲や動画を取り込めます",
                    systemImage: "arrow.down.circle",
                    description: Text("YouTube や Spotify などのリンクを、上の欄に貼り付けてください。\n再生リストやアルバムのリンクなら、まとめて取り込めます。動画は、下の「形式」で選びます。")
                )
                .allowsHitTesting(false)
            }
        }
    }

    private func items(_ ids: Set<DownloadItem.ID>) -> [DownloadItem] {
        downloads.items.filter { ids.contains($0.id) }
    }

    @ViewBuilder private func menu(for items: [DownloadItem]) -> some View {
        let finished = items.compactMap(\.finished)
        if items.contains(where: \.canStart) {
            Button("ダウンロード") { downloads.start(items) }
        }
        if !finished.isEmpty {
            ForEach(copyTargets) { target in
                Button(target.title) { downloads.copy(items, to: target.browser) }
            }
            if finished.contains(where: { !$0.format.isVideo }) {
                AddToPlaylistMenu(targets: playlistTargets) { playlists, id in downloads.add(items, to: id, in: playlists) }
            }
            Button("Finder に表示") { NSWorkspace.shared.activateFileViewerSelecting(finished.map(\.destination)) }
        }
        if !items.isEmpty {
            Divider()
            Button("一覧から消す") { downloads.remove(items) }
        }
    }

    // MARK: - 下のボタン

    private var actionBar: some View {
        // 横に入り切らないときは、ボタンの文字が切れないように、縦に並べる
        ViewThatFits(in: .horizontal) {
            HStack {
                formatPicker
                Spacer(minLength: 0)
                actionButtons
            }
            VStack(alignment: .trailing) {
                formatPicker
                actionButtons
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(12)
    }

    private var formatPicker: some View {
        Picker("形式", selection: $downloads.format) {
            Section("曲") { formatChoices(MediaFormat.songs) }
            Section("動画") { formatChoices(MediaFormat.videos) }
        }
        .fixedSize()
        .help("M4A は、YouTube の音声を変換せずに保存します。動画は 1080p までで、iPod にコピーするときに iPod 用に変換します")
    }

    private func formatChoices(_ formats: [MediaFormat]) -> some View {
        ForEach(formats) { format in
            Text(format.name).tag(format)
        }
    }

    @ViewBuilder private var actionButtons: some View {
        if !finishedItems.isEmpty {
            Button("済んだものを一覧から消す") { downloads.remove(finishedItems) }
        }
        Button(readyItems.isEmpty ? "ダウンロード" : "\(downloads.format.counted(readyItems.count))をダウンロード") { downloads.start(readyItems) }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return)
            .disabled(readyItems.isEmpty)
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let format: MediaFormat
    let retry: () -> Void
    let check: () -> Void

    /// 動画として取り込めるか。Spotify の曲は、曲としてだけ取り込める。
    private var isVideo: Bool { format.isVideo && item.spotify == nil }

    private var details: [String] { isVideo ? [item.video?.channel ?? ""] : [item.tags.artist, item.tags.album] }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.picture) { image in
                ArtworkView(image: image)
            } placeholder: {
                ArtworkView(image: nil)
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(isVideo ? item.videoTitle : item.tags.title)
                Text(details.filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if case .failed(let reason) = item.state {
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
            }
            .lineLimit(1)
            Spacer()
            status
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var status: some View {
        switch item.state {
        case .searching:
            ProgressView()
                .controlSize(.small)
                .help("YouTube で、同じ曲を探しています")
        case .undecided:
            Button("確認", systemImage: "exclamationmark.triangle.fill") { check() }
                .help("音を取る動画を選びます")
        case .ready:
            if let duration = item.duration {
                Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .waiting:
            Text("待っています")
                .foregroundStyle(.secondary)
        case .downloading(let fraction):
            ProgressView(value: fraction)
                .progressViewStyle(.circular)
                .controlSize(.small)
        case .done:
            if item.hasLyrics {
                Image(systemName: "quote.bubble")
                    .foregroundStyle(.secondary)
                    .help("歌詞もあります")
            }
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Button("もう一度") { retry() }
        }
    }
}

private struct LookupRow: View {
    let lookup: LinkLookup
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                if let count = lookup.searchedCount, let total = lookup.totalCount {
                    Text("同じ曲を YouTube で探しています… \(count) / \(total) 曲")
                } else if let total = lookup.totalCount {
                    Text("リンクを調べています… \(lookup.found.count) / \(total) 曲")
                } else {
                    Text("リンクを調べています…")
                }
                Text(lookup.link.absoluteString)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("やめる", systemImage: "xmark.circle.fill") { cancel() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("やめる")
        }
        .padding(.vertical, 4)
    }
}
