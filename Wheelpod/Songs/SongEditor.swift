import SwiftUI
import UniformTypeIdentifiers

/// 直す曲を読み込んでから、`SongEditor` を出す。
struct SongEditSheet: View {
    let songs: [FileItem]
    let save: (SongEdit) -> Void

    @State private var readCount = 0
    @State private var original: CommonInfo?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if let original {
                SongEditor(original: original, save: save)
            } else {
                // あとから大きくすると、中身がはみ出すことがあるので、先に同じ大きさにしておく
                SongEditor(original: blank, save: save)
                    .hidden()
                VStack(spacing: 12) {
                    ProgressView("曲の情報を読んでいます", value: Double(readCount), total: Double(songs.count))
                        .frame(width: 280)
                    Button("キャンセル") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 560)
        .task {
            var common: CommonInfo?
            for song in songs {
                let info = await SongInfo.read(from: song.url)
                guard !Task.isCancelled else { return }
                readCount += 1
                // 読めない曲は、書き換えるときに知らせる
                if let info { common = common?.combined(with: info) ?? CommonInfo(info) }
            }
            var result = common ?? blank
            result.songCount = songs.count
            original = result
        }
    }

    private var blank: CommonInfo {
        var info = CommonInfo(SongInfo(format: ""))
        info.songCount = songs.count
        return info
    }
}

/// 何曲かに共通の情報。
nonisolated struct CommonInfo {
    var songCount = 1
    /// 曲によって値の違う項目は、入っていない。
    private(set) var texts: [SongChanges.Field: String]
    /// 曲によって違えば `nil`。
    private(set) var artwork: Data?
    private(set) var hasSameArtwork = true

    init(_ info: SongInfo) {
        let tags = info.tags.editable
        texts = Dictionary(uniqueKeysWithValues: SongChanges.Field.allCases.map { ($0, tags[$0]) })
        artwork = info.artwork
    }

    func combined(with info: SongInfo) -> CommonInfo {
        var common = self
        let other = CommonInfo(info)
        common.songCount += 1
        common.texts = texts.filter { other.texts[$0] == $1 }
        common.hasSameArtwork = hasSameArtwork && artwork == other.artwork
        if !common.hasSameArtwork { common.artwork = nil }
        return common
    }

    /// 入力欄に最初に出す値。
    var tags: SongTags {
        var tags = SongTags()
        for (field, text) in texts { tags[field] = text }
        return tags
    }

    /// 入力欄で変えたところ。値の違う項目は、何か入力したときだけ変える。
    func edit(to edited: SongTags, artwork: Data?) -> SongEdit {
        let edited = edited.trimmed
        var edit = SongEdit(artwork: artwork)
        for field in SongChanges.Field.allCases where edited[field] != texts[field] ?? "" {
            edit.texts[field] = edited[field]
        }
        return edit
    }
}

/// 曲名やジャケットなどを変える画面。何曲かあるときは、変えたところだけを、全部の曲で同じにする。
struct SongEditor: View {
    let original: CommonInfo
    let save: (SongEdit) -> Void

    @State private var tags: SongTags
    @State private var newArtwork: Data?
    @State private var isChoosingImage = false
    @State private var isImageUnreadable = false
    @Environment(\.dismiss) private var dismiss

    init(original: CommonInfo, save: @escaping (SongEdit) -> Void) {
        self.original = original
        self.save = save
        _tags = State(initialValue: original.tags)
    }

    private var edit: SongEdit { original.edit(to: tags, artwork: newArtwork) }
    private var isSingle: Bool { original.songCount == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !isSingle {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(original.songCount) 曲をまとめて編集")
                        .font(.headline)
                    Text("変えた欄だけが、全部の曲で同じになります。ほかの欄は、曲ごとの値のまま残ります。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 20) {
                artwork
                Form {
                    if isSingle { field("曲名", .title, $tags.title) }
                    field("アーティスト", .artist, $tags.artist)
                    field("アルバム", .album, $tags.album)
                    field("アルバムアーティスト", .albumArtist, $tags.albumArtist, prompt: "アーティストと同じ")
                    if isSingle { field("トラック番号", .track, $tags.track) }
                    field("年", .year, $tags.year)
                }
                .textFieldStyle(.roundedBorder)
                .onChange(of: tags.track) { _, text in tags.track = Self.trackNumber(from: text) }
            }
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save(edit)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(edit.isEmpty)
            }
        }
        .padding(20)
        .fileImporter(isPresented: $isChoosingImage, allowedContentTypes: [.image]) { result in
            if let url = try? result.get() { useImage(try? Data(contentsOf: url)) }
        }
        .alert("この画像は読めませんでした", isPresented: $isImageUnreadable) {}
    }

    private func field(
        _ label: String, _ field: SongChanges.Field, _ text: Binding<String>, prompt: String = ""
    ) -> some View {
        TextField(label, text: text, prompt: Text(original.texts[field] == nil ? "（複数の値）" : prompt))
    }

    private var artwork: some View {
        VStack(spacing: 8) {
            ArtworkView(data: newArtwork ?? original.artwork)
                .frame(width: 160, height: 160)
            Button("画像を選ぶ…") { isChoosingImage = true }
            Text(original.hasSameArtwork || newArtwork != nil ? "画像のドラッグもできます" : "いまは、曲によって違います")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 160)
        .contentShape(.rect)
        .dropDestination(for: DroppedImage.self) { images, _ in useImage(images.first?.data) }
    }

    /// 「3」か「3/12」の形。M4A には、数字しか入れられない。
    static func trackNumber(from text: String) -> String {
        (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text)
            .filter { ("0"..."9").contains($0) || $0 == "/" }
    }

    private func useImage(_ data: Data?) {
        if let artwork = data.flatMap(Artwork.squareJPEG(fromPhoto:)) {
            newArtwork = artwork
        } else {
            isImageUnreadable = true
        }
    }
}

/// Finder のファイルか、ほかのアプリからドラッグした画像。
nonisolated private struct DroppedImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { DroppedImage(data: $0) }
        ProxyRepresentation(importing: { (url: URL) in
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            return DroppedImage(data: try Data(contentsOf: url))
        })
    }
}
