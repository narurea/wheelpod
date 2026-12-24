import SwiftUI

/// 選んだ曲の、曲名などの入力欄。何曲か選んでいるときは、まとめて同じ値にする。
struct TagEditor: View {
    let items: [DownloadItem]
    let downloads: DownloadList

    /// 選んだものを、動画として取り込むか。Spotify の曲は、曲としてだけ取り込める。
    private var isVideo: Bool {
        items.allSatisfy { ($0.finished?.format ?? downloads.format).isVideo && $0.spotify == nil }
    }

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView(
                downloads.format.isVideo ? "動画を選ぶと、題名を直せます" : "曲を選ぶと、曲名などを直せます",
                systemImage: downloads.format.isVideo ? "film" : "music.note"
            )
        } else if isVideo {
            VideoTitleEditor(items: items)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if items.count > 1 {
                        Text("\(items.count) 曲をまとめて編集")
                            .font(.headline)
                    }
                    Group {
                        field("曲名", \.title)
                            .disabled(items.count > 1)
                        field("アーティスト", \.artist)
                        field("アルバム", \.album)
                        field("アルバムアーティスト", \.albumArtist, prompt: "アーティストと同じ")
                        HStack(alignment: .top) {
                            field("トラック番号", \.track)
                                .disabled(items.count > 1)
                            field("年", \.year)
                        }
                    }
                    .disabled(!items.allSatisfy(\.canEdit))
                    if let item = items.first, items.count == 1 {
                        LabeledField(label: "保存先") {
                            Text((["Music"] + item.tags.trimmed.location(withExtension: songFormat.fileExtension)).joined(separator: "/"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if item.spotify != nil {
                            Divider()
                            VideoPicker(item: item, downloads: downloads)
                        }
                    }
                }
                .padding()
            }
        }
    }

    private var songFormat: MediaFormat {
        let format = items.first?.finished?.format ?? downloads.format
        return format.isVideo ? .m4a : format
    }

    private func field(
        _ label: String, _ tag: WritableKeyPath<SongTags, String> & Sendable, prompt: String = ""
    ) -> some View {
        let values = Set(items.map { $0.tags[keyPath: tag] })
        let value = Binding {
            values.count == 1 ? items[0].tags[keyPath: tag] : ""
        } set: { newValue in
            // 値の違う曲を選んだだけのときに、空で上書きしない
            guard values.count == 1 || !newValue.isEmpty else { return }
            for item in items { item.tags[keyPath: tag] = newValue }
        }
        return LabeledField(label: label) {
            TextField(label, text: value, prompt: Text(values.count > 1 ? "（複数の値）" : prompt))
                .textFieldStyle(.roundedBorder)
        }
    }
}

/// 動画の題名の入力欄。
private struct VideoTitleEditor: View {
    let items: [DownloadItem]

    var body: some View {
        if let item = items.first, items.count == 1 {
            @Bindable var item = item
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledField(label: "題名") {
                        TextField("題名", text: $item.videoTitle, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .disabled(!item.canEdit)
                    }
                    LabeledField(label: "保存先") {
                        Text("Videos/" + SongTags(title: item.videoTitle).trimmed.videoFileName(withExtension: MediaFormat.mp4.fileExtension))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Mac には、このままの画質で残します。iPod にコピーするときに、iPod 用に変換します。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        } else {
            ContentUnavailableView("\(items.count) 本の動画を選んでいます", systemImage: "film")
        }
    }
}

/// 上に小さな見出しの付いた欄。
private struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            content
        }
    }
}
