import Foundation
import Observation

/// 取り込む曲1つ。
@Observable
final class DownloadItem: Identifiable {
    enum State {
        case ready
        case waiting
        /// どこまで進んだか（0〜1）。分からない間は `nil`。
        case downloading(Double?)
        case done(SongDownload)
        case failed(String)
    }

    let video: VideoInfo
    var tags: SongTags
    fileprivate(set) var state = State.ready
    /// ダウンロードしたときに、歌詞も見つかったか。
    fileprivate(set) var hasLyrics = false

    fileprivate init(_ video: VideoInfo) {
        self.video = video
        tags = video.guessedTags
    }

    /// ダウンロードを始められるか。始めた後は、曲名なども変えられない。
    var canStart: Bool {
        switch state {
        case .ready, .failed: true
        case .waiting, .downloading, .done: false
        }
    }

    /// 終わったダウンロード。
    var finished: SongDownload? {
        if case .done(let download) = state { download } else { nil }
    }
}

/// 調べている途中のリンク。
@Observable
final class LinkLookup: Identifiable {
    let link: URL
    fileprivate(set) var found: Set<DownloadItem.ID> = []
    /// 再生リストの曲の数。
    fileprivate(set) var totalCount: Int?
    fileprivate var task: Task<Void, Never>?

    fileprivate init(_ link: URL) {
        self.link = link
    }
}

/// リンクから取り込む曲の一覧。
@Observable
final class DownloadList {
    private static let formatKey = "songFormat"
    /// 同時に調べるリンクの数。
    private static let maxLookupCount = 3

    private(set) var items: [DownloadItem] = []
    private(set) var lookups: [LinkLookup] = []
    var selection: Set<DownloadItem.ID> = []
    var format: SongFormat {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: Self.formatKey) }
    }
    /// ダウンロードの間も iPod へコピーできるように、コピーとは別にする。
    let queue = WorkQueue()

    private let library: Library
    private let tools: () -> Toolbox
    private let lyricsSearch: LyricsSearch

    /// - Parameter tools: 使うツール。途中で yt-dlp を更新することがあるので、始めるたびに調べる。
    init(library: Library, tools: @escaping () -> Toolbox = { .current }, lyricsSearch: LyricsSearch = LyricsSearch()) {
        self.library = library
        self.tools = tools
        self.lyricsSearch = lyricsSearch
        let saved = UserDefaults.standard.string(forKey: Self.formatKey)
        format = saved.flatMap(SongFormat.init) ?? .m4a
    }

    // MARK: - リンクを調べる

    /// 文章の中のリンク。
    static func links(in text: String) -> [URL] {
        text.split(whereSeparator: \.isWhitespace).compactMap { URL(string: String($0)) }.filter(isWebLink)
    }

    private static func isWebLink(_ link: URL) -> Bool {
        ["http", "https"].contains(link.scheme?.lowercased()) && link.host()?.isEmpty == false
    }

    /// リンクの先にある曲を、一覧に加える。
    func add(_ links: [URL]) {
        let links = links.filter(Self.isWebLink)
        guard !links.isEmpty else { return }
        selection = []
        lookups += links.map { LinkLookup($0) }
        startLookups()
    }

    private func startLookups() {
        for lookup in lookups.prefix(Self.maxLookupCount) where lookup.task == nil {
            lookup.task = Task {
                await read(lookup)
                lookups.removeAll { $0 === lookup }
                startLookups()
            }
        }
    }

    private func read(_ lookup: LinkLookup) async {
        let (videos, continuation) = AsyncStream.makeStream(of: VideoInfo.self)
        let tools = tools()
        async let reading = LinkReader.read(lookup.link, with: tools, found: continuation)
        for await video in videos {
            lookup.found.insert(insert(video).id)
            lookup.totalCount = video.playlistCount
        }
        // すぐに曲名などを直せるように、見つけた曲を選んでおく
        if selection.isEmpty { selection = lookup.found }
        do {
            let problems = try await reading
            guard !problems.isEmpty || lookup.found.isEmpty else { return }
            if lookup.found.isEmpty, problems.count <= 1 {
                let reason = problems.first?.reason ?? "曲が見つかりませんでした。"
                queue.show(WorkReport(title: "このリンクは取り込めません", message: "\(reason)\n\(lookup.link)", isWarning: true))
            } else {
                queue.show(WorkReport(title: "取り込めない曲が \(problems.count) 曲あります", problems: problems, isWarning: true))
            }
        } catch is CancellationError {
            return
        } catch {
            queue.show(WorkReport(title: "リンクを調べられませんでした", message: explanation(of: error), isWarning: true))
        }
    }

    /// 一覧に加える。すでにあれば、それを返す。
    @discardableResult func insert(_ video: VideoInfo) -> DownloadItem {
        // 済んだ曲は、形式などを変えて取り込み直せるように、新しいものと入れ替える
        items.removeAll { $0.video.id == video.id && $0.finished != nil }
        if let existing = items.first(where: { $0.video.id == video.id }) { return existing }
        let item = DownloadItem(video)
        items.append(item)
        return item
    }

    func cancel(_ lookup: LinkLookup) {
        lookup.task?.cancel()
        // まだ始めていないものは、取り消すタスクがない
        if lookup.task == nil { lookups.removeAll { $0 === lookup } }
    }

    // MARK: - ダウンロード

    /// ダウンロードして、ライブラリに置く。
    func start(_ items: [DownloadItem]) {
        let items = items.filter(\.canStart)
        guard !items.isEmpty else { return }
        for item in items {
            item.tags = item.tags.trimmed
            if item.tags.title.isEmpty { item.tags.title = item.video.title }
        }
        let place = library.browser.place
        var downloads = items.map { ($0, SongDownload(video: $0.video, tags: $0.tags, format: format, library: place)) }
        Task {
            let existing = downloads.filter { FileItem(url: $0.1.destination) != nil }.map(\.0.id)
            var replaceable: Set<DownloadItem.ID> = []
            if !existing.isEmpty {
                let answer = await ask(
                    "同じ名前の曲が、ライブラリに \(existing.count) 曲あります",
                    "置き換えると、いまあるファイルはゴミ箱に移ります。",
                    buttons: ["置き換える", "置き換えずに残す", "キャンセル"]
                )
                switch answer {
                case 0: replaceable = Set(existing)
                case 1: downloads.removeAll { existing.contains($0.0.id) }
                default: return
                }
            }
            // 確認している間に、ほかの操作で始まったものを除く
            downloads.removeAll { !$0.0.canStart }
            guard !downloads.isEmpty else { return }
            for (item, _) in downloads { item.state = .waiting }
            queue.add("曲をダウンロードしています") { [self, downloads, replaceable] work in
                await run(downloads, replacing: replaceable, in: work)
            }
        }
    }

    /// - Parameter replaceable: 同じ名前のファイルを置き換えてよい曲。
    private func run(
        _ downloads: [(DownloadItem, SongDownload)], replacing replaceable: Set<DownloadItem.ID>, in work: Work
    ) async -> WorkReport {
        let tools = tools()
        var placed: Set<URL> = []
        var lyricsCount = 0
        var problems: [FileProblem] = []
        for (index, (item, download)) in downloads.enumerated() {
            guard !Task.isCancelled else {
                item.state = .ready
                continue
            }
            work.detail = "\(index + 1) / \(downloads.count) 曲・\(download.tags.title)"
            item.state = .downloading(nil)

            // いっしょにダウンロードした曲どうしは、同じ名前でも置き換えない
            let replaces = replaceable.contains(item.id) && !placed.contains(download.destination)
            let (updates, continuation) = AsyncStream.makeStream(of: Double?.self, bufferingPolicy: .bufferingNewest(1))
            async let running = download.run(
                with: tools, lyricsSearch: lyricsSearch, replacingExisting: replaces, progress: continuation
            )
            for await fraction in updates {
                item.state = .downloading(fraction)
                work.fraction = (Double(index) + (fraction ?? 1)) / Double(downloads.count)
            }
            do {
                item.hasLyrics = try await running
                if item.hasLyrics { lyricsCount += 1 }
                item.state = .done(download)
                placed.insert(download.destination)
                await library.browser.refresh()
            } catch is CancellationError {
                item.state = .ready
            } catch {
                let problem = FileProblem(name: download.tags.title, error: error)
                item.state = .failed(problem.reason)
                problems.append(problem)
            }
        }
        return report(doneCount: placed.count, lyricsCount: lyricsCount, problems: problems, isCancelled: Task.isCancelled)
    }

    private func report(doneCount: Int, lyricsCount: Int, problems: [FileProblem], isCancelled: Bool) -> WorkReport {
        guard isCancelled || !problems.isEmpty else {
            return WorkReport(
                title: "\(doneCount) 曲をダウンロードしました",
                message: lyricsCount > 0 ? "\(lyricsCount) 曲は、歌詞も見つかりました。" : nil
            )
        }
        return WorkReport(
            title: isCancelled ? "ダウンロードを中止しました" : "\(problems.count) 曲をダウンロードできませんでした",
            message: doneCount > 0 ? "\(doneCount) 曲はダウンロードできています。" : nil,
            problems: problems, isWarning: !problems.isEmpty
        )
    }

    // MARK: - 済んだ曲

    /// ダウンロードした曲を、ジャケットと一緒に、同じ階層にコピーする。
    func copy(_ items: [DownloadItem], to browser: FileBrowser) {
        forEachLibrary(of: items) { browser.mirror($0, from: $1) }
    }

    /// ダウンロードした曲を iPod にコピーして、プレイリストに足す。
    func add(_ items: [DownloadItem], to id: Playlist.ID, in playlists: PlaylistLibrary) {
        forEachLibrary(of: items) { playlists.add($0, from: $1, to: id) }
    }

    private func forEachLibrary(of items: [DownloadItem], _ action: ([URL], Place) -> Void) {
        for (library, downloads) in Dictionary(grouping: items.compactMap(\.finished), by: \.library) {
            var files = downloads.map(\.destination)
            for cover in downloads.compactMap(\.folderCover) where !files.contains(cover) && FileItem(url: cover) != nil {
                files.append(cover)
            }
            action(files, library)
        }
    }

    /// 一覧から消す。ダウンロードした曲のファイルは、そのまま残る。
    func remove(_ removed: [DownloadItem]) {
        // ダウンロードしている間は、一覧に残す
        let ids = Set(removed.filter { $0.canStart || $0.finished != nil }.map(\.id))
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }
}
