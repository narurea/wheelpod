import SwiftUI

/// 「iPod にコピー」などの行き先。
struct CopyTarget: Identifiable {
    let title: String
    let browser: FileBrowser

    var id: URL { browser.place.root }
}

/// 選んだものを、iPod か Mac の同じ場所にコピーするボタン。
struct CopyButton: View {
    let targets: [CopyTarget]
    let isDisabled: Bool
    let copy: (FileBrowser) -> Void

    var body: some View {
        if targets.count > 1 {
            Menu("コピー", systemImage: "square.and.arrow.down.on.square") {
                ForEach(targets) { target in
                    Button(target.title) { copy(target.browser) }
                }
            }
            .disabled(isDisabled)
        } else {
            Button(targets.first?.title ?? "iPod にコピー", systemImage: "square.and.arrow.down.on.square") {
                if let target = targets.first { copy(target.browser) }
            }
            .labelStyle(.titleAndIcon)
            .help(targets.isEmpty ? "iPod をつなぐと使えます" : "選んだものを、同じ場所にコピー")
            .disabled(targets.isEmpty || isDisabled)
        }
    }
}

/// iPod とライブラリで共通の、ファイルの画面。
struct FileBrowserView<Header: View>: View {
    @Bindable var browser: FileBrowser
    let copyTargets: [CopyTarget]
    let playlistTargets: [PlaylistTarget]
    /// 一覧の上に出すもの。この画面の外に置くと、情報欄がウインドウの上端から始まらず、一覧の1行目が薄くなる。
    @ViewBuilder let header: Header

    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if browser.results != nil {
                searchStatus
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup {
                Button("新規フォルダ", systemImage: "folder.badge.plus") { browser.createFolder() }
                    .help("新規フォルダ")
                    .disabled(browser.results != nil)
                Button("削除", systemImage: "trash") { browser.delete(browser.selection) }
                    .help("選んだものを削除")
                    .disabled(browser.selection.isEmpty)
            }
            ToolbarSpacer(.fixed)
            if !playlistTargets.isEmpty {
                ToolbarItem {
                    AddToPlaylistMenu(targets: playlistTargets) { playlists, id in
                        playlists.add(browser.selection.map(\.item.url), from: browser.place, to: id)
                    }
                    .help("選んだものをプレイリストに追加")
                    .disabled(browser.selection.isEmpty)
                }
            }
            ToolbarItem {
                CopyButton(targets: copyTargets, isDisabled: browser.selection.isEmpty) { target in
                    target.mirror(browser.selection.map(\.item.url), from: browser.place)
                }
            }
        }
        .infoPanel {
            ZStack {
                if browser.selection.isEmpty || selectedFile != nil {
                    SongInspector(file: selectedFile, browser: browser)
                } else {
                    SelectionInspector(items: browser.selection.map(\.item), browser: browser)
                }
            }
        }
        .searchable(text: $browser.query, placement: .toolbar, prompt: "曲・アーティスト・アルバム")
        .searchFocused($isSearchFieldFocused)
        .onChange(of: browser.searchRequestCount) { isSearchFieldFocused = true }
        .sheet(item: $browser.editRequest) { request in
            SongEditSheet(songs: request.songs) { browser.edit(request.songs, $0) }
        }
        .focusedSceneValue(browser)
        .task { await browser.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await browser.refresh() }
        }
    }

    private var selectedFile: FileItem? {
        guard browser.selection.count == 1, let item = browser.selection.first?.item, !item.isFolder else { return nil }
        return item
    }

    @ViewBuilder private var content: some View {
        switch browser.state {
        case .loading:
            ProgressView()
        case .loaded:
            FileOutline(browser: browser, copyTargets: copyTargets, playlistTargets: playlistTargets)
                .overlay {
                    if browser.results != nil {
                        if browser.resultCount == 0, !browser.isSearching { ContentUnavailableView.search(text: browser.query) }
                    } else if browser.isEmpty {
                        emptyMessage
                    }
                }
        case .failed(let message):
            ContentUnavailableView {
                Label("開けませんでした", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("もう一度読み込む") { Task { await browser.refresh() } }
            }
        }
    }

    private var searchStatus: some View {
        HStack(spacing: 8) {
            Text("\(browser.resultCount) 件見つかりました")
            if browser.isSearching {
                ProgressView()
                    .controlSize(.small)
                Text("曲の情報も調べています…")
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 28)
    }

    private var emptyMessage: some View {
        ContentUnavailableView(
            "まだ何も入っていません",
            systemImage: "music.note",
            description: Text("曲や動画を Finder からドラッグすると、ここにコピーします。")
        )
        // 一覧が、ドラッグしたものを受け取れるようにする
        .allowsHitTesting(false)
    }
}

/// メニューバーの「ファイル」。
struct FileCommands: Commands {
    @FocusedValue(FileBrowser.self) private var browser

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新規フォルダ") { browser?.createFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(browser == nil || browser?.results != nil)
            Button("情報を編集…") { browser.map { $0.beginEditing($0.selection.map(\.item)) } }
                .keyboardShortcut("i")
                .disabled(browser?.selection.isEmpty != false)
            Button("名前を変更") { browser?.beginRenamingSelection() }
                .disabled(browser?.selection.count != 1)
            Button("削除…", action: delete)
                .keyboardShortcut(.delete)
                .disabled(browser?.selection.isEmpty != false)
            Divider()
            Button("読み込み直す") { Task { await browser?.refresh() } }
                .keyboardShortcut("r")
                .disabled(browser == nil)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("検索") { browser?.beginSearch() }
                .keyboardShortcut("f")
                .disabled(browser == nil)
        }
    }

    private func delete() {
        // 名前の入力中の ⌘⌫ は、文字を消す操作
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
            editor.deleteToBeginningOfLine(nil)
        } else if let browser {
            browser.delete(browser.selection)
        }
    }
}
