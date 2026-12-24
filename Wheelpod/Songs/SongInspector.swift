import SwiftUI

extension View {
    /// 右側に「情報」の欄を付ける。開いているかどうかは、どの画面でも共通にする。
    func infoPanel(@ViewBuilder _ panel: () -> some View) -> some View {
        modifier(InfoPanel(panel: panel()))
    }
}

private struct InfoPanel<Panel: View>: ViewModifier {
    let panel: Panel

    @AppStorage("showsInfoPanel") private var isPresented = true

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
                    ArtworkView(image: info.artwork.flatMap { NSImage(data: $0) }.map { Image(nsImage: $0) })
                }
                VStack(alignment: .leading, spacing: 2) {
                    let tags = info?.tags ?? SongTags()
                    Text(tags.title.isEmpty ? file.name : tags.title)
                        .font(.headline)
                    Group {
                        if !tags.artist.isEmpty { Text(tags.artist) }
                        if !tags.album.isEmpty { Text(tags.album) }
                    }
                    .foregroundStyle(.secondary)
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
