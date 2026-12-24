import SwiftUI

/// 選んだ曲の、曲名などの入力欄。何曲か選んでいるときは、まとめて同じ値にする。
struct TagEditor: View {
    let items: [DownloadItem]
    let downloads: DownloadList

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView("曲を選ぶと、曲名などを直せます", systemImage: "music.note")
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
                        labeled("保存先") {
                            Text((["Music"] + item.tags.trimmed.location(withExtension: downloads.format.fileExtension)).joined(separator: "/"))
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
        return labeled(label) {
            TextField(label, text: value, prompt: Text(values.count > 1 ? "（複数の値）" : prompt))
                .textFieldStyle(.roundedBorder)
        }
    }

    private func labeled(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
