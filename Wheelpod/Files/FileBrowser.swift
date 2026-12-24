import AppKit
import Observation

/// 情報を直す画面に出す曲。
struct SongEditRequest: Identifiable {
    let id = UUID()
    let songs: [FileItem]
}

/// 1つの場所（ライブラリか iPod）の中身と、その操作。
@Observable
final class FileBrowser {
    enum State: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    let place: Place
    let root: FileNode
    private(set) var state = State.loading
    private(set) var isEmpty = false
    /// 選んでいるもの。フォルダとその中身を両方選んでいるときは、フォルダだけが入る。
    private(set) var selection: [FileNode] = []
    /// 読み込み直した回数。
    private(set) var refreshCount = 0
    var editRequest: SongEditRequest?

    /// 検索欄に入力した言葉。
    var query = "" {
        didSet { if query != oldValue { updateSearch() } }
    }
    /// 見つかったものを中身にした、仮のフォルダ。検索していなければ `nil`。
    private(set) var results: FileNode?
    private(set) var resultCount = 0
    /// まだ調べている途中か。
    private(set) var isSearching = false
    /// 検索欄に移るように頼まれた回数。
    private(set) var searchRequestCount = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private lazy var index = SongIndex(place: place)

    @ObservationIgnored weak var outline: FileOutlineController?
    /// コピーや削除で、空き容量が変わったときに呼ぶ。
    @ObservationIgnored var onSizeChange: () -> Void = {}
    /// 名前や場所を変えたときに呼ぶ。
    @ObservationIgnored var onMove: ([(from: URL, to: URL)]) -> Void = { _ in }
    @ObservationIgnored var lyricsSearch = LyricsSearch()
    /// 使うツール。途中で更新することがあるので、使うたびに調べる。
    @ObservationIgnored var tools: () -> Toolbox = { .current }
    let player: Player
    private let work: WorkQueue

    init(place: Place, work: WorkQueue, player: Player) {
        self.place = place
        self.work = work
        self.player = player
        root = FileNode(item: FileItem(folder: place.root))
    }

    // MARK: - 読み込み

    /// 中身を読み込み直す。開いているフォルダは、その中も読み込み直す。
    func refresh() async {
        await load(root)
        if results != nil { startSearch() }
        refreshCount += 1
    }

    func load(_ folder: FileNode) async {
        do {
            let (items, isEmpty) = try await Self.contents(of: folder.item.url, in: place)
            // 名前の入力中に一覧を作り直すと、入力が消えてしまう
            guard outline?.isRenaming != true else { return }
            folder.setChildren(items)
            if folder === root {
                state = .loaded
                self.isEmpty = isEmpty
            }
        } catch {
            if folder === root {
                state = .failed(explanation(of: error))
                return
            }
            folder.setChildren([])
        }
        // 検索している間は、見つかったものを出している
        if results == nil { outline?.reload(folder) }

        for child in folder.children ?? [] {
            if child.isExpanded {
                await load(child)
            } else {
                child.unloadChildren()
            }
        }
    }

    @concurrent
    private static func contents(of folder: URL, in place: Place) async throws -> (items: [FileItem], isEmpty: Bool) {
        guard folder == place.root else { return (try FileItem.contents(of: folder), false) }
        try place.prepare()
        let items = try FileItem.contents(of: folder)
        guard place.kind == .library else { return (items, items.isEmpty) }
        // ライブラリには、いつも Music フォルダがある
        return (items, try items.count == 1 && FileItem.contents(of: place.musicFolder).isEmpty)
    }

    // MARK: - 検索

    /// 一覧に出しているもの。
    var shownRoot: FileNode { results ?? root }

    /// 検索の結果に出す、ファイルの場所。
    func location(of item: FileItem) -> String {
        let folders = (place.components(of: item.url) ?? []).dropLast()
        // `Music` や `Videos` は、ほかにフォルダがないときだけ出す
        return (folders.count > 1 ? folders.dropFirst() : folders).joined(separator: "/").precomposedStringWithCanonicalMapping
    }

    /// 検索欄に入力できるようにする。
    func beginSearch() {
        searchRequestCount += 1
    }

    private func updateSearch() {
        if SongIndex.words(in: query).isEmpty {
            guard results != nil else { return }
            searchTask?.cancel()
            isSearching = false
            results = nil
            resultCount = 0
            outline?.reload(root)
        } else if results == nil {
            results = FileNode(item: root.item)
            showResults()
            startSearch()
        } else {
            showResults()
        }
    }

    /// ファイルを調べ直して、曲の情報を読んでいく。見つかったものは、そのつど一覧に足す。
    private func startSearch() {
        searchTask?.cancel()
        isSearching = true
        searchTask = Task {
            await index.reload()
            guard !Task.isCancelled else { return }
            showResults()
            var shown = ContinuousClock.now
            while await index.readMoreTags() {
                // 曲が多いときに、一覧を作り直してばかりにならないようにする
                guard shown.duration(to: .now) > .milliseconds(300) else { continue }
                showResults()
                shown = .now
            }
            guard !Task.isCancelled else { return }
            showResults()
            isSearching = false
        }
    }

    private func showResults() {
        // 名前の入力中に一覧を作り直すと、入力が消えてしまう
        guard let results, outline?.isRenaming != true else { return }
        let items = index.items(matching: query)
        guard results.children?.map(\.item) != items else { return }
        results.setChildren(items, matchedBy: \.url.path)
        resultCount = items.count
        outline?.reload(results)
    }

    // MARK: - 選択

    func select(_ nodes: [FileNode]) {
        let selected = Set(nodes.map(ObjectIdentifier.init))
        let outermost = nodes.filter { node in
            !node.ancestors.contains { selected.contains(ObjectIdentifier($0)) }
        }
        // 変わらないときに代入すると、画面を無駄に作り直してしまう
        guard !outermost.elementsEqual(selection, by: ===) else { return }
        selection = outermost
    }

    // MARK: - 再生

    /// 曲か、フォルダの最初の曲から再生する。動画は、ほかのアプリで開く。
    func play(_ item: FileItem) {
        if SongOrder.isSong(item) {
            player.play(item, in: place)
        } else if !item.isFolder, VideoFile.isVideo(item.url) {
            guard !NSWorkspace.shared.open(item.url) else { return }
            Task { await ask("「\(item.name)」を開けませんでした", "この動画を開けるアプリがありません。", buttons: ["OK"]) }
        } else if item.isFolder {
            Task {
                if let song = await SongOrder.firstSong(in: item.url) { player.play(song, in: place) }
            }
        }
    }

    /// 再生か一時停止。まだ何も流していなければ、選んでいる曲か、最初の曲から再生する。
    func togglePlayback() {
        guard player.song == nil else { return player.toggle() }
        play(selection.map(\.item).first { $0.isFolder || SongOrder.isSong($0) } ?? shownRoot.children?.first?.item ?? root.item)
    }

    // MARK: - 操作

    /// - Parameter folder: 作る場所。`nil` なら、選んでいるものから決める。
    func createFolder(in folder: FileNode? = nil) {
        let folder = folder ?? folderForNewItems
        Task {
            do {
                let url = try await FileOperations.createFolder(in: folder.item.url, of: place)
                await load(folder)
                if let node = folder.children?.first(where: { $0.item.name == url.lastPathComponent }) {
                    outline?.beginRenaming(node)
                }
            } catch {
                await ask("フォルダを作れませんでした", explanation(of: error), buttons: ["OK"])
            }
        }
    }

    private var folderForNewItems: FileNode {
        guard selection.count == 1, let node = selection.first else { return root }
        return node.item.isFolder ? node : node.parent ?? root
    }

    func beginRenamingSelection() {
        guard selection.count == 1, let node = selection.first else { return }
        outline?.beginRenaming(node)
    }

    /// 名前の入力が終わったときに呼ぶ。名前が空か、前と同じなら、変えない。
    func rename(_ node: FileNode, to name: String) {
        Task {
            if !name.isEmpty, name != node.item.name {
                do {
                    let renamed = try await FileOperations.rename(node.item, to: name, in: place)
                    onMove([(node.item.url, renamed.url)])
                    node.item = renamed
                } catch {
                    await ask("名前を変更できませんでした", explanation(of: error), buttons: ["OK"])
                }
            }
            // 入力の間に止めていた読み込みも、ここで行う
            await refresh()
        }
    }

    func delete(_ nodes: [FileNode]) {
        let items = nodes.map(\.item)
        guard let first = items.first else { return }
        let subject = items.count == 1 ? "「\(first.name)」" : "\(items.count) 個の項目"
        Task {
            let answer = switch place.kind {
            case .library:
                await ask(
                    "\(subject)をゴミ箱に移しますか？",
                    "iPod にコピーしたものは、そのまま残ります。",
                    buttons: ["ゴミ箱に移す", "キャンセル"]
                )
            case .device:
                await ask(
                    "\(subject)を iPod から削除しますか？",
                    "ゴミ箱には入らず、すぐに消えます。この操作は取り消せません。",
                    buttons: ["削除", "キャンセル"], isDestructive: true
                )
            }
            guard answer == 0 else { return }
            work.add(place.kind == .library ? "ゴミ箱に移しています" : "iPod から削除しています") { [self] work in
                work.detail = subject
                player.stop(playing: items.map(\.url))
                let problems = await FileOperations.delete(items, from: place)
                await refresh()
                onSizeChange()
                guard !problems.isEmpty else { return nil }
                return WorkReport(title: "削除できなかったものがあります", problems: problems, isWarning: true)
            }
        }
    }

    // MARK: - 曲の情報

    /// 選んだ曲や、フォルダの中の全部の曲の情報を直す画面を出す。
    func beginEditing(_ items: [FileItem]) {
        Task {
            let songs = await SongFile.editableSongs(in: items)
            if songs.isEmpty {
                await ask("編集できる曲がありません", "曲名などを変えられるのは、MP3 と M4A の曲です。", buttons: ["OK"])
            } else {
                editRequest = SongEditRequest(songs: songs)
            }
        }
    }

    /// 曲名やジャケットなどを変える。
    func edit(_ songs: [FileItem], _ edit: SongEdit) {
        work.add("曲の情報を変えています") { [self] work in
            var changedCount = 0
            var unchangedCount = 0
            var problems: [FileProblem] = []
            var failure: String?
            for (index, song) in songs.enumerated() {
                guard !Task.isCancelled else { break }
                work.detail = song.name
                if songs.count > 1 {
                    work.detail = "\(index + 1) / \(songs.count) 曲・\(song.name)"
                    work.fraction = Double(index) / Double(songs.count)
                }
                do {
                    if try await SongFile.apply(edit, to: song, in: place) {
                        changedCount += 1
                        player.refreshInfo(of: song.url)
                    } else {
                        unchangedCount += 1
                    }
                } catch let problem as FileProblem {
                    problems.append(problem)
                } catch {
                    if !Task.isCancelled { failure = explanation(of: error) }
                    break
                }
            }
            let isCancelled = Task.isCancelled
            await refresh()
            onSizeChange()
            guard !isCancelled || changedCount > 0 else { return nil }

            let subject = songs.count == 1 ? "「\(songs[0].name)」" : "\(changedCount > 0 ? changedCount : songs.count) 曲"
            var notes: [String] = []
            if let failure { notes.append(failure) }
            let restCount = songs.count - changedCount - unchangedCount - problems.count
            if restCount > 0, songs.count > 1 { notes.append("残りの \(restCount) 曲は変えていません。") }
            if unchangedCount > 0, songs.count > 1 { notes.append("\(unchangedCount) 曲は、もう同じ内容でした。") }
            if !problems.isEmpty, changedCount > 0 { notes.append("\(problems.count) 曲は変えられませんでした。") }
            if changedCount > 0 {
                notes.append(
                    place.kind == .library
                        ? "変える前のファイルは、ゴミ箱にあります。iPod の曲も変えるには、もう一度 iPod にコピーしてください。"
                        : "Mac のライブラリにある曲は、変わっていません。" + Self.databaseHint
                )
            }
            let title = if changedCount > 0 {
                "\(subject)の情報を変えました"
            } else if failure != nil || !problems.isEmpty {
                "\(subject)の情報を変えられませんでした"
            } else {
                "\(subject)の情報は、もう同じ内容でした"
            }
            return WorkReport(
                title: title, message: notes.isEmpty ? nil : notes.joined(), problems: problems,
                isWarning: failure != nil || !problems.isEmpty
            )
        }
    }

    // MARK: - 歌詞

    /// 曲か、フォルダの中の全部の曲の歌詞を探す。もう歌詞のある曲は、そのままにする。
    func findLyrics(in items: [FileItem]) {
        work.add("歌詞を探しています") { [self] work in
            let songs = await Playlist.songs(in: items.map(\.url))
            var foundCount = 0
            var existingCount = 0
            var problems: [FileProblem] = []
            var failure: String?
            for (index, song) in songs.enumerated() {
                guard !Task.isCancelled else { break }
                let name = FileItem.name(of: song)
                work.detail = "\(index + 1) / \(songs.count) 曲・\(name)"
                work.fraction = Double(index) / Double(songs.count)
                do {
                    switch try await findLyrics(for: song) {
                    case .found: foundCount += 1
                    case .existing: existingCount += 1
                    case .missing(let reason): problems.append(FileProblem(name: name, reason: reason))
                    }
                } catch {
                    // 通信や書き込みの失敗は、続けても同じ結果になる
                    if !Task.isCancelled { failure = explanation(of: error) }
                    break
                }
            }
            await refresh()
            onSizeChange()

            var notes: [String] = []
            if let failure { notes.append(failure) }
            if failure != nil, foundCount > 0 { notes.append("\(foundCount) 曲は見つかっています。") }
            if foundCount > 0, !problems.isEmpty { notes.append("\(problems.count) 曲は見つかりませんでした。") }
            if existingCount > 0 { notes.append("\(existingCount) 曲には、もう歌詞があります。") }
            if foundCount > 0, place.kind == .library { notes.append(Self.copyHint) }
            let title = if failure != nil {
                "歌詞を探せませんでした"
            } else if foundCount > 0 {
                "\(foundCount) 曲の歌詞が見つかりました"
            } else if songs.isEmpty {
                "歌詞を探せる曲がありませんでした"
            } else {
                problems.isEmpty ? "新しく見つかった歌詞はありませんでした" : "歌詞は見つかりませんでした"
            }
            return WorkReport(
                title: title, message: notes.isEmpty ? nil : notes.joined(), problems: problems, isWarning: failure != nil
            )
        }
    }

    private enum LyricsResult {
        case found
        case existing
        case missing(String)
    }

    private func findLyrics(for song: URL) async throws -> LyricsResult {
        guard await LyricsFile.read(for: song) == nil else { return .existing }
        guard let info = await SongInfo.read(from: song), !info.tags.title.isEmpty, !info.tags.artist.isEmpty else {
            return .missing("曲名とアーティスト名が入っていないので、探せません。")
        }
        guard let lyrics = try await lyricsSearch.find(info.tags, duration: info.duration) else {
            return .missing("見つかりませんでした。")
        }
        try await LyricsFile.save(lyrics, for: song, in: place)
        return .found
    }

    /// 貼り付けたり直したりした歌詞を書き込む。空なら、歌詞を消す。
    func saveLyrics(_ text: String, for song: FileItem) {
        work.add("歌詞を保存しています") { [self] work in
            work.detail = song.name
            let lyrics = Lyrics(text)
            let report: WorkReport
            do {
                try await LyricsFile.save(lyrics, for: song.url, in: place)
                report = WorkReport(
                    title: "「\(song.name)」の歌詞を\(lyrics == nil ? "消しました" : "保存しました")",
                    message: lyrics != nil && place.kind == .library ? Self.copyHint : nil
                )
            } catch {
                report = WorkReport(
                    title: "「\(song.name)」の歌詞を保存できませんでした", message: explanation(of: error), isWarning: true
                )
            }
            await refresh()
            onSizeChange()
            return report
        }
    }

    private static let copyHint = "iPod でも見るには、曲を iPod にコピーしてください。"

    /// Rockbox は、データベースを自動では更新しない。
    private static let databaseHint =
        "iPod の「データベース」に出すには、iPod で「設定」→「一般設定」→「データベース」→「更新する」を選んでください。"

    // MARK: - コピーと移動

    /// `urls` を `folder` に落としたときの動作。
    func dropOperation(for urls: [URL], into folder: FileNode) -> NSDragOperation {
        guard !urls.isEmpty else { return [] }
        guard urls.allSatisfy({ place.components(of: $0) != nil }) else { return .copy }
        let target = folder.item.url.path
        let isInsideItself = urls.contains { target == $0.path || target.hasPrefix($0.path + "/") }
        let changesNothing = urls.allSatisfy { $0.deletingLastPathComponent().path == target }
        return isInsideItself || changesNothing ? [] : .move
    }

    func move(_ urls: [URL], into folder: FileNode) {
        Task {
            let (moved, problems) = await FileOperations.move(urls, into: folder.item.url, of: place)
            onMove(moved)
            await refresh()
            guard let first = problems.first else { return }
            let others = problems.count > 1 ? "（ほかに \(problems.count - 1) 個）" : ""
            await ask("移動できませんでした", "「\(first.name)」\(others): \(first.reason)", buttons: ["OK"])
        }
    }

    /// どのフォルダにも重ねずに落としたときに、入れるフォルダ。FAT32 では大文字と小文字を区別しないので、「MUSIC」なども含める。
    func defaultFolder(for urls: [URL]) -> FileNode? {
        let names = Set(urls.map { place.defaultFolder(for: $0).lastPathComponent })
        guard names.count == 1, let name = names.first else { return nil }
        return root.children?.first { $0.item.isFolder && $0.item.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// コピーのあとに行うこと。コピー先のファイルを受け取り、結果の題名を返す。
    typealias CopyFollowUp = ([URL]) async -> String?

    /// `folder` の中にコピーする。
    func add(_ urls: [URL], into folder: URL, then followUp: CopyFollowUp? = nil) {
        copy(urls.map { CopySource(url: $0, folder: folder) }, then: followUp)
    }

    /// 曲は `Music` に、動画は `Videos` にコピーする。
    func add(_ urls: [URL], then followUp: CopyFollowUp? = nil) {
        copy(urls.map { CopySource(url: $0, folder: place.defaultFolder(for: $0)) }, then: followUp)
    }

    /// ほかの場所にあるものを、同じ階層にコピーする。
    func mirror(_ urls: [URL], from other: Place, then followUp: CopyFollowUp? = nil) {
        copy(CopySource.mirroring(urls, from: other, to: place), then: followUp)
    }

    private func copy(_ sources: [CopySource], then followUp: CopyFollowUp?) {
        guard !sources.isEmpty else { return }
        work.add(place.kind == .library ? "Mac のライブラリにコピーしています" : "iPod にコピーしています") { [self] work in
            let ffmpeg = tools().ffmpeg
            let plan: CopyPlan
            do {
                plan = try await Self.makePlan(copying: sources, to: place, ffmpeg: ffmpeg)
            } catch is CancellationError {
                return nil
            } catch {
                return WorkReport(title: "コピーできませんでした", message: explanation(of: error), isWarning: true)
            }

            let replacesConflicts: Bool
            if plan.conflicts.isEmpty {
                replacesConflicts = false
            } else {
                let answer = await ask(
                    "同じ名前のファイルが、コピー先に \(plan.conflicts.count) 個あります",
                    "大きさか変更日が違います。置き換えると、いま"
                        + (place.kind == .library ? " Mac にあるファイルはゴミ箱に移ります。" : " iPod にあるファイルは消えます。"),
                    buttons: ["置き換える", "置き換えずに残す", "コピーを中止"]
                )
                guard answer < 2 else { return nil }
                replacesConflicts = answer == 0
            }

            let (updates, continuation) = AsyncStream.makeStream(of: CopyProgress.self, bufferingPolicy: .bufferingNewest(1))
            async let running = plan.run(replacingConflicts: replacesConflicts, ffmpeg: ffmpeg, progress: continuation)
            for await progress in updates {
                show(progress, in: work)
            }
            let result = await running
            await refresh()
            onSizeChange()
            var report = report(on: result)
            if result.interruption != .cancelled, let title = await followUp?(plan.targets) {
                report.addTitle(title)
            }
            return report
        }
    }

    @concurrent
    private static func makePlan(copying sources: [CopySource], to place: Place, ffmpeg: URL) async throws -> CopyPlan {
        try place.prepare()
        return try await CopyPlan(copying: sources, to: place).measuringVideos(with: ffmpeg)
    }

    private func show(_ progress: CopyProgress, in work: Work) {
        let copied = progress.copiedBytes.formatted(.byteCount(style: .file))
        let total = progress.totalBytes.formatted(.byteCount(style: .file))
        let state = progress.conversion.map { "iPod 用に変換しています \($0.formatted(.percent.precision(.fractionLength(0))))" }
        work.detail = "\(progress.number) / \(progress.fileCount) 個・\(state ?? "\(copied) / \(total)")・\(progress.name)"
        work.fraction = progress.fraction
    }

    private func report(on result: CopyResult) -> WorkReport {
        let title: String
        var notes: [String] = []
        switch result.interruption {
        case .cancelled:
            title = "コピーを中止しました"
        case .failed(let message):
            title = "コピーを途中で止めました"
            notes.append(message)
        case nil where result.copiedCount > 0:
            title = "\(result.copiedCount) 個のファイルをコピーしました"
        case nil:
            title = result.problems.isEmpty ? "新しくコピーするファイルはありませんでした" : "コピーできませんでした"
        }
        if result.interruption != nil, result.copiedCount > 0 {
            notes.append("\(result.copiedCount) 個はコピーできています。")
        }
        if result.unchangedCount > 0 {
            notes.append("\(result.unchangedCount) 個は、同じものがすでにありました。")
        }
        if result.keptCount > 0 {
            notes.append("\(result.keptCount) 個は、置き換えずに残しました。")
        }
        if !result.problems.isEmpty {
            notes.append("\(result.problems.count) 個はコピーできませんでした。")
        }
        if place.kind == .device {
            if result.copiedCount > result.copiedVideoCount { notes.append(Self.databaseHint) }
            if result.copiedVideoCount > 0 { notes.append("動画は、iPod の「ファイル」から選ぶと見られます。") }
        }
        return WorkReport(
            title: title,
            message: notes.isEmpty ? nil : notes.joined(),
            problems: result.problems,
            isWarning: !result.problems.isEmpty || (result.interruption != nil && result.interruption != .cancelled)
        )
    }
}
