import SwiftUI

extension View {
    /// 右側に「情報」の欄を付ける。開いているかどうかは、どの画面でも共通にする。
    func infoPanel(@ViewBuilder _ panel: () -> some View) -> some View {
        modifier(InfoPanel(panel: panel()))
    }
}

/// 「情報」の欄を開いているかどうかの、保存先。
enum InfoPanelSetting {
    static let key = "showsInfoPanel"
}

private struct InfoPanel<Panel: View>: ViewModifier {
    let panel: Panel

    @AppStorage(InfoPanelSetting.key) private var isPresented = true

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: $isPresented) {
                // これより広くできると、ウインドウを小さくしたときに、右にはみ出す
                panel.inspectorColumnWidth(min: 220, ideal: 240, max: 320)
            }
            .toolbar {
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button("情報", systemImage: "info.circle") { isPresented.toggle() }
                        .help(isPresented ? "情報を隠す" : "情報を表示")
                }
            }
    }
}

/// 正方形に切り抜いたジャケット。
struct ArtworkView: View {
    let image: Image?

    init(image: Image?) {
        self.image = image
    }

    init(data: Data?) {
        image = data.flatMap { NSImage(data: $0) }.map { Image(nsImage: $0) }
    }

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(0.4)
                        .foregroundStyle(.secondary)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 6))
    }
}

/// 選んだファイルの、曲名やジャケットなど。
struct SongInspector: View {
    let file: FileItem?
    let browser: FileBrowser

    /// 読み込み終わった情報。選び直したときは、次の情報を読み込むまで前のものを出しておく。
    @State private var loaded: (file: FileItem, info: SongInfo?)?

    var body: some View {
        // `Group` だと、中身が切り替わるときに `task` が取り消されて、情報が出ないことがある
        ZStack {
            if file == nil {
                ContentUnavailableView("曲を選ぶと、情報が出ます", systemImage: "music.note")
            } else if let loaded {
                details(of: loaded.file, loaded.info)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: file) {
            guard let file else {
                loaded = nil
                return
            }
            let info = await SongInfo.read(from: file.url)
            if !Task.isCancelled { loaded = (file, info) }
        }
    }

    private func details(of file: FileItem, _ info: SongInfo?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let info {
                    ArtworkView(data: info.artwork)
                }
                VStack(alignment: .leading, spacing: 2) {
                    let tags = info?.tags ?? SongTags()
                    Text(info?.title(for: file) ?? file.name)
                        .font(.headline)
                    Group {
                        if !tags.artist.isEmpty { Text(tags.artist) }
                        if !tags.album.isEmpty { Text(tags.album) }
                    }
                    .foregroundStyle(.secondary)
                }
                if info != nil {
                    if SongFile.canEdit(file.url) {
                        Button("編集…", systemImage: "pencil") { browser.beginEditing([file]) }
                    } else if !VideoFile.isVideo(file.url) {
                        Text("曲名などを変えられるのは、MP3 と M4A の曲です。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 6) {
                    ForEach(rows(for: file, info), id: \.label) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.label)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(row.value)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.callout)
                if Playlist.isSong(file.url) { LyricsSection(song: file, browser: browser) }
            }
            .textSelection(.enabled)
            .padding()
        }
    }

    private func rows(for file: FileItem, _ info: SongInfo?) -> [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if let info {
            rows = [
                ("アルバムアーティスト", info.tags.albumArtist),
                ("トラック番号", info.tags.track),
                ("年", info.tags.year),
                ("ジャンル", info.genre),
                ("長さ", info.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? ""),
                ("形式", info.format),
            ]
        }
        rows.append(("サイズ", file.size.formatted(.byteCount(style: .file))))
        return rows.filter { !$0.value.isEmpty }
    }
}

/// 何曲か選んでいるときの欄。
struct SelectionInspector: View {
    /// 選んでいるもの。フォルダは、中の曲を全部選んでいるのと同じに扱う。
    let items: [FileItem]
    let browser: FileBrowser

    /// 中にある曲の数と、そのうちの、書き換えられる曲の数。
    @State private var counts: (all: Int, editable: Int)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: items.count == 1 ? "folder" : "square.stack")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text(items.count == 1 ? items[0].name : "\(items.count) 個を選んでいます")
                .font(.headline)
                .multilineTextAlignment(.center)
            if let counts {
                Text(counts.all == 0 ? "曲は入っていません" : "\(counts.all) 曲")
                    .foregroundStyle(.secondary)
                if counts.editable > 0 {
                    Button("まとめて編集…", systemImage: "pencil") { browser.beginEditing(items) }
                }
                if counts.editable < counts.all {
                    Text("曲名などを変えられるのは、MP3 と M4A の曲です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: items) {
            let songs = await Playlist.songs(in: items.map(\.url))
            if !Task.isCancelled { counts = (songs.count, songs.count(where: SongFile.canEdit)) }
        }
    }
}
