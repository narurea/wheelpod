import SwiftUI

/// 情報欄の、歌詞のところ。
struct LyricsSection: View {
    private struct Source: Hashable {
        let song: URL
        let refreshCount: Int
    }

    private struct Editing: Identifiable {
        let id = UUID()
        let song: FileItem
        let text: String
    }

    let song: FileItem
    let browser: FileBrowser

    @State private var loaded: (song: URL, lyrics: Lyrics?)?
    @State private var editing: Editing?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("歌詞")
                .font(.headline)
            if let loaded, loaded.song == song.url {
                if let lyrics = loaded.lyrics {
                    LyricsText(lyrics: lyrics, player: browser.player, song: song.url)
                        .id(song.url)
                    Button("歌詞を編集…", systemImage: "pencil") { edit(lyrics.text) }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack { buttons }
                        VStack(alignment: .leading) { buttons }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: Source(song: song.url, refreshCount: browser.refreshCount)) {
            let lyrics = await LyricsFile.read(for: song.url)
            if !Task.isCancelled { loaded = (song.url, lyrics) }
        }
        .sheet(item: $editing) { editing in
            LyricsEditor(songName: editing.song.name, text: editing.text) { browser.saveLyrics($0, for: editing.song) }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("歌詞を探す", systemImage: "magnifyingglass") { browser.findLyrics(in: [song]) }
            .help("歌詞のサイト LRCLIB で探します")
        Button("貼り付ける…", systemImage: "doc.on.clipboard") { edit("") }
    }

    private func edit(_ text: String) {
        editing = Editing(song: song, text: text)
    }
}

/// 歌詞の文。時刻のある歌詞は、再生に合わせて、歌っている行を目立たせる。
private struct LyricsText: View {
    let lyrics: Lyrics
    let player: Player
    let song: URL

    private var currentLine: Int? {
        guard lyrics.isSynced, player.song?.url == song else { return nil }
        return lyrics.currentLine(at: player.time)
    }

    var body: some View {
        let currentLine = currentLine
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        // 何も書いていない行も、間奏などとして空けておく
                        Text(line.text.isEmpty ? " " : line.text)
                            .foregroundStyle(currentLine == nil || currentLine == index ? .primary : .tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .id(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: 260)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
            .onChange(of: currentLine) { _, line in
                guard let line else { return }
                withAnimation { scroll.scrollTo(line, anchor: .center) }
            }
        }
    }
}

/// 歌詞を貼り付けたり、直したりする画面。
private struct LyricsEditor: View {
    let songName: String
    let original: String
    let save: (String) -> Void

    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(songName: String, text: String, save: @escaping (String) -> Void) {
        self.songName = songName
        original = text
        self.save = save
        _text = State(initialValue: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("「\(songName)」の歌詞")
                .font(.headline)
                .lineLimit(1)
            TextEditor(text: $text)
                .font(.body)
                .border(.separator)
            Text("行の頭に [01:23.45] のような時刻があると、再生に合わせて進みます。そのときは、時刻のない行は iPod に出ません。全部消して保存すると、歌詞のファイルもなくなります。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save(text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text == original)
            }
        }
        .padding(20)
        .frame(width: 520, height: 520)
    }
}
