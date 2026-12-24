import SwiftUI
import UniformTypeIdentifiers

/// 曲名やジャケットなどを変える画面。
struct SongEditor: View {
    let info: SongInfo
    let save: (SongChanges) -> Void

    @State private var tags: SongTags
    @State private var newArtwork: Data?
    @State private var isChoosingImage = false
    @State private var isImageUnreadable = false
    @Environment(\.dismiss) private var dismiss

    init(info: SongInfo, save: @escaping (SongChanges) -> Void) {
        self.info = info
        self.save = save
        _tags = State(initialValue: info.tags.editable)
    }

    private var changes: SongChanges {
        SongChanges(from: info.tags, to: tags, artwork: newArtwork)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 20) {
            HStack(alignment: .top, spacing: 20) {
                artwork
                Form {
                    TextField("曲名", text: $tags.title)
                    TextField("アーティスト", text: $tags.artist)
                    TextField("アルバム", text: $tags.album)
                    TextField("アルバムアーティスト", text: $tags.albumArtist, prompt: Text("アーティストと同じ"))
                    TextField("トラック番号", text: $tags.track)
                    TextField("年", text: $tags.year)
                }
                .textFieldStyle(.roundedBorder)
                .onChange(of: tags.track) { _, text in tags.track = Self.trackNumber(from: text) }
            }
            HStack {
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save(changes)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(changes.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .fileImporter(isPresented: $isChoosingImage, allowedContentTypes: [.image]) { result in
            if let url = try? result.get() { useImage(try? Data(contentsOf: url)) }
        }
        .alert("この画像は読めませんでした", isPresented: $isImageUnreadable) {}
    }

    private var artwork: some View {
        VStack(spacing: 8) {
            ArtworkView(data: newArtwork ?? info.artwork)
                .frame(width: 160)
            Button("画像を選ぶ…") { isChoosingImage = true }
            Text("画像のドラッグもできます")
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
