import Observation
import SwiftUI

/// iPod 1台の、すべてのプレイリスト。
///
/// 編集した内容は、すぐに iPod に書き込む。読み書きは、頼まれた順に1つずつ行う。
@Observable
final class PlaylistLibrary {
    private(set) var playlists: [Playlist] = []
    private(set) var isLoaded = false
    /// 読み込めなかった理由。
    private(set) var problem: String?
    /// 画面で開いているプレイリスト。
    var shownID: Playlist.ID? {
        didSet { if shownID != oldValue { selection = [] } }
    }
    /// 開いているプレイリストで選んでいる曲。
    var selection: Set<Playlist.Entry.ID> = []

    let browser: FileBrowser
    private let work: WorkQueue
    private let player: Player

    @ObservationIgnored private var lastTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCount = 0
    /// 編集して、まだ書き込み始めていないもの。
    @ObservationIgnored private var unsaved: Set<Playlist.ID> = []

    init(browser: FileBrowser, work: WorkQueue, player: Player) {
        self.browser = browser
        self.work = work
        self.player = player
    }

    var place: Place { browser.place }
    var shown: Playlist? { playlist(shownID) }

    private func playlist(_ id: Playlist.ID?) -> Playlist? {
        playlists.first { $0.id == id }
    }

    // MARK: - 読み書き

    @discardableResult
    private func enqueue(_ operation: @escaping () async -> Void) -> Task<Void, Never> {
        let earlier = lastTask
        pendingCount += 1
        let task = Task {
            await earlier?.value
            await operation()
            pendingCount -= 1
        }
        lastTask = task
        return task
    }

    var isBusy: Bool { pendingCount > 0 }

    /// 頼まれた読み書きが終わるまで待つ。
    func finish() async {
        while isBusy { await lastTask?.value }
    }

    func refresh() {
        enqueue { [self] in
            do {
                let found = try await Playlist.all(in: place)
                // 読んでいる間に編集したら、編集した方を残し、書き込んだあとで読み直す
                guard unsaved.isEmpty else { return refresh() }
                playlists = found.map { playlist in
                    var playlist = playlist
                    if let old = playlists.first(where: { $0.url.path == playlist.url.path }) { playlist.keepIDs(of: old) }
                    return playlist
                }
                problem = nil
            } catch {
                problem = explanation(of: error)
            }
            isLoaded = true
            showExisting()
        }
    }

    /// 開いているものがなくなったら、最初のものを開く。
    private func showExisting() {
        if shown == nil { shownID = playlists.first?.id }
        let entries = Set(shown?.entries.map(\.id) ?? [])
        if !selection.isSubset(of: entries) { selection.formIntersection(entries) }
    }

    private func edit(_ id: Playlist.ID, _ change: (inout Playlist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        change(&playlists[index])
        showExisting()
        unsaved.insert(id)
        enqueue { [self] in
            // 続けて編集したときは、最後の内容を1回だけ書き込む
            guard unsaved.remove(id) != nil, let playlist = playlist(id) else { return }
            do {
                try await playlist.save(in: place)
            } catch {
                tell("「\(playlist.name)」を保存できませんでした", error)
                refresh()
            }
        }
    }

    private func tell(_ title: String, _ error: any Error) {
        // 閉じるまで待つと、次の読み書きが止まってしまう
        Task { await ask(title, explanation(of: error), buttons: ["OK"]) }
    }

    // MARK: - プレイリストの操作

    /// 名前を聞いて、新しく作る。やめたときや、作れなかったときは `nil`。
    @discardableResult
    func create() async -> Playlist.ID? {
        guard let name = await askForName("新規プレイリスト", name: "", button: "作成") else { return nil }
        return await create(named: name)
    }

    func create(named name: String) async -> Playlist.ID? {
        var id: Playlist.ID?
        await enqueue { [self] in
            do {
                let playlist = try await Playlist.create(named: name, in: place)
                insert(playlist)
                id = playlist.id
            } catch {
                tell("プレイリストを作れませんでした", error)
            }
        }.value
        return id
    }

    private func insert(_ playlist: Playlist) {
        playlists.append(playlist)
        playlists.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        shownID = playlist.id
    }

    func rename(_ id: Playlist.ID) async {
        guard let old = playlist(id)?.name,
              let name = await askForName("「\(old)」の新しい名前", name: old, button: "変更"), name != old
        else { return }
        await rename(id, to: name)
    }

    func rename(_ id: Playlist.ID, to name: String) async {
        await enqueue { [self] in
            guard let playlist = playlist(id) else { return }
            do {
                let url = try await playlist.renamed(to: name, in: place)
                guard var renamed = self.playlist(id) else { return }
                renamed.changeFile(to: url)
                playlists.removeAll { $0.id == id }
                insert(renamed)
            } catch {
                tell("名前を変更できませんでした", error)
            }
        }.value
    }

    func delete(_ id: Playlist.ID) async {
        guard let playlist = playlist(id) else { return }
        let answer = await ask(
            "プレイリスト「\(playlist.name)」を iPod から削除しますか？",
            "この操作は取り消せません。曲のファイルは、iPod に残ります。",
            buttons: ["削除", "キャンセル"], isDestructive: true
        )
        guard answer == 0 else { return }
        await enqueue { [self] in
            guard let playlist = self.playlist(id), let item = FileItem(url: playlist.url) else { return refresh() }
            if let problem = await FileOperations.delete([item], from: place).first {
                tell("削除できませんでした", problem)
            } else {
                playlists.removeAll { $0.id == id }
                showExisting()
            }
        }.value
    }

    // MARK: - 曲の操作

    /// 曲を足す。フォルダなら、中の曲を全部足す。iPod にない曲は、先に iPod にコピーする。
    ///
    /// - Parameters:
    ///   - source: `urls` のある場所。ライブラリでも iPod でもなければ `nil`。
    ///   - entry: この曲の前に入れる。`nil` なら、最後に足す。
    func add(_ urls: [URL], from source: Place?, to id: Playlist.ID, before entry: Playlist.Entry.ID? = nil) {
        let insert = { [self] (urls: [URL]) async -> String? in
            let songs = await Playlist.songs(in: urls)
            guard !songs.isEmpty, let name = playlist(id)?.name else { return nil }
            edit(id) { playlist in
                let index = playlist.entries.firstIndex { $0.id == entry } ?? playlist.entries.endIndex
                playlist.entries.insert(contentsOf: songs.map(Playlist.Entry.init(file:)), at: index)
            }
            return "「\(name)」に \(songs.count) 曲を追加しました"
        }
        if source == place {
            Task {
                let title = await insert(urls)
                work.show(WorkReport(title: title ?? "追加できる曲がありませんでした", isWarning: title == nil))
            }
        } else if let source {
            browser.mirror(urls, from: source, then: insert)
        } else {
            browser.add(urls, into: place.musicFolder, then: insert)
        }
    }

    /// 曲を外す。曲のファイルは残る。
    func remove(_ entries: Set<Playlist.Entry.ID>, from id: Playlist.ID) {
        edit(id) { $0.entries.removeAll { entries.contains($0.id) } }
    }

    func move(_ offsets: IndexSet, to destination: Int, in id: Playlist.ID) {
        edit(id) { $0.entries.move(fromOffsets: offsets, toOffset: destination) }
    }

    /// iPod の中で曲やフォルダを移したら、プレイリストに書いてある場所も直す。
    func update(moved: [(from: URL, to: URL)]) {
        enqueue { [self] in
            for var playlist in playlists where playlist.update(moved: moved) {
                edit(playlist.id) { $0 = playlist }
            }
        }
    }

    // MARK: - 再生

    /// プレイリストの順に再生する。Mac で再生できない曲や、見つからない曲は飛ばす。
    func play(_ id: Playlist.ID, from entry: Playlist.Entry.ID? = nil) {
        Task {
            let first = playlist(id)?.entries.firstIndex { $0.id == entry } ?? 0
            guard var current = await song(in: id, at: first, forward: true) else {
                await ask("再生できる曲がありません", "このプレイリストの曲は、見つからないか、Mac で再生できない形式です。", buttons: ["OK"])
                return
            }
            player.play(current.song) { [self] _, forward in
                let entries = playlist(id)?.entries ?? []
                // 流している間に外した曲なら、その場所に来た曲へ進む
                let index = entries.firstIndex { $0.id == current.entry }
                let next = forward ? (index.map { $0 + 1 } ?? current.index) : (index ?? current.index) - 1
                guard let found = await song(in: id, at: next, forward: forward) else { return nil }
                current = found
                return found.song
            }
        }
    }

    private func song(
        in id: Playlist.ID, at start: Int, forward: Bool
    ) async -> (song: FileItem, entry: Playlist.Entry.ID, index: Int)? {
        let entries = playlist(id)?.entries ?? []
        var index = start
        while entries.indices.contains(index) {
            if let song = await Self.song(at: entries[index].file) { return (song, entries[index].id, index) }
            index += forward ? 1 : -1
        }
        return nil
    }

    @concurrent
    private static func song(at file: URL) async -> FileItem? {
        FileItem(url: file).flatMap { SongOrder.isSong($0) ? $0 : nil }
    }

    /// 再生か一時停止。まだ何も流していなければ、選んでいる曲か、最初の曲から再生する。
    func togglePlayback() {
        guard player.song == nil else { return player.toggle() }
        guard let shown else { return }
        play(shown.id, from: shown.entries.first { selection.contains($0.id) }?.id)
    }

    func isPlaying(_ entry: Playlist.Entry) -> Bool {
        player.song?.url == entry.file
    }
}
