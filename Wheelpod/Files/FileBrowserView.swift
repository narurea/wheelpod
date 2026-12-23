import SwiftUI

/// 「iPod にコピー」などの行き先。
struct CopyTarget: Identifiable {
    let title: String
    let browser: FileBrowser

    var id: URL { browser.place.root }
}

/// iPod とライブラリで共通の、ファイルの画面。
struct FileBrowserView: View {
    let browser: FileBrowser
    let copyTargets: [CopyTarget]

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItemGroup {
                    Button("新規フォルダ", systemImage: "folder.badge.plus") { browser.createFolder() }
                        .help("新規フォルダ")
                    Button("削除", systemImage: "trash") { browser.delete(browser.selection) }
                        .help("選んだものを削除")
                        .disabled(browser.selection.isEmpty)
                }
                ToolbarSpacer(.fixed)
                ToolbarItem { copyButton }
            }
            .focusedSceneValue(browser)
            .task { await browser.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await browser.refresh() }
            }
    }

    @ViewBuilder private var content: some View {
        switch browser.state {
        case .loading:
            ProgressView()
        case .loaded:
            FileOutline(browser: browser, copyTargets: copyTargets)
                .overlay {
                    if browser.isEmpty { emptyMessage }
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

    private var emptyMessage: some View {
        ContentUnavailableView(
            "まだ何も入っていません",
            systemImage: "music.note",
            description: Text("曲の入ったフォルダを Finder からドラッグすると、ここにコピーします。")
        )
        // 一覧が、ドラッグしたものを受け取れるようにする
        .allowsHitTesting(false)
    }

    @ViewBuilder private var copyButton: some View {
        if copyTargets.count > 1 {
            Menu("コピー", systemImage: "square.and.arrow.down.on.square") {
                ForEach(copyTargets) { target in
                    Button(target.title) { copySelection(to: target) }
                }
            }
            .disabled(browser.selection.isEmpty)
        } else {
            Button(copyTargets.first?.title ?? "iPod にコピー", systemImage: "square.and.arrow.down.on.square") {
                if let target = copyTargets.first { copySelection(to: target) }
            }
            .labelStyle(.titleAndIcon)
            .help(copyTargets.isEmpty ? "iPod をつなぐと使えます" : "選んだものを、同じ場所にコピー")
            .disabled(copyTargets.isEmpty || browser.selection.isEmpty)
        }
    }

    private func copySelection(to target: CopyTarget) {
        target.browser.mirror(browser.selection.map(\.item.url), from: browser.place)
    }
}

/// メニューバーの「ファイル」。
struct FileCommands: Commands {
    @FocusedValue(FileBrowser.self) private var browser

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新規フォルダ") { browser?.createFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(browser == nil)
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
