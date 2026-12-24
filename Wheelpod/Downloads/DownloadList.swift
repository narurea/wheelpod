import Foundation
import Observation

/// 取り込む曲か動画1つ。
@Observable
final class DownloadItem: Identifiable {
    enum State {
        /// 音を取る動画を探している。
        case searching
        /// 合う動画がはっきりしないので、選んでもらうのを待っている。
        case undecided
        case ready
        case waiting
        /// どこまで進んだか（0〜1）。分からない間は `nil`。
        case downloading(Double?)
        case done(MediaDownload)
        case failed(String)
    }

    /// 同じ曲かどうかを見分けるためのもの。
    let key: String
    /// 音を取る動画。
    fileprivate(set) var video: VideoInfo?
    /// Spotify のリンクから加えたときの、もとの曲。
    fileprivate(set) var spotify: SpotifySong?
    /// 音を取る動画として選べるもの。
    fileprivate(set) var candidates: [VideoInfo] = []
    var tags: SongTags
    /// 動画として取り込むときの題名。
    var videoTitle: String
    fileprivate(set) var state: State
    /// ダウンロードしたときに、歌詞も見つかったか。
    fileprivate(set) var hasLyrics = false

    fileprivate init(_ video: VideoInfo) {
        key = video.id
        self.video = video
        tags = video.guessedTags
        videoTitle = video.title
        state = .ready
    }

    fileprivate init(_ song: SpotifySong) {
        key = Self.key(of: song)
        spotify = song
        tags = song.tags
        videoTitle = song.tags.title
        state = .searching
    }

    fileprivate static func key(of song: SpotifySong) -> String { "spotify " + song.id }

    /// ダウンロードを始められるか。
    var canStart: Bool {
        switch state {
        case .ready, .failed: video != nil
        case .searching, .undecided, .waiting, .downloading, .done: false
        }
    }

    /// 曲名などを変えられるか。
    var canEdit: Bool {
        switch state {
        case .searching, .undecided, .ready, .failed: true
        case .waiting, .downloading, .done: false
        }
    }

    /// 音を取る動画を変えられるか。
    var canChooseVideo: Bool {
        if case .searching = state { false } else { canEdit }
    }

    var picture: URL? { spotify?.cover ?? video?.thumbnail }
    var duration: Double? { spotify?.duration ?? video?.duration }

    /// 終わったダウンロード。
    var finished: MediaDownload? {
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
    /// Spotify の曲のうち、YouTube で探し終わった数。ほかのリンクでは `nil`。
    fileprivate(set) var searchedCount: Int?
    fileprivate var task: Task<Void, Never>?

    fileprivate init(_ link: URL) {
        self.link = link
    }
}

/// リンクから取り込む曲や動画の一覧。
@Observable
final class DownloadList {
    private static let formatKey = "songFormat"
    /// 同時に調べるリンクの数。
    private static let maxLookupCount = 3
    /// 1つのリンクの中で、YouTube で同時に探す曲の数。
    private static let maxSearchCount = 3

    private(set) var items: [DownloadItem] = []
    private(set) var lookups: [LinkLookup] = []
    var selection: Set<DownloadItem.ID> = []
    var format: MediaFormat {
        didSet { defaults.set(format.rawValue, forKey: Self.formatKey) }
    }
    /// ダウンロードの間も iPod へコピーできるように、コピーとは別にする。
    let queue = WorkQueue()

    private let library: Library
    private let defaults: UserDefaults
    private let tools: () -> Toolbox
    private let lyricsSearch: LyricsSearch
    private let spotify: SpotifyReader
    private let videoSearch: VideoSearch

    /// - Parameter tools: 使うツール。途中で yt-dlp を更新することがあるので、始めるたびに調べる。
    init(
        library: Library, tools: @escaping () -> Toolbox = { .current }, lyricsSearch: LyricsSearch = LyricsSearch(),
        spotify: SpotifyReader = SpotifyReader(), videoSearch: VideoSearch = VideoSearch(),
        defaults: UserDefaults = .standard
    ) {
        self.library = library
        self.defaults = defaults
        self.tools = tools
        self.lyricsSearch = lyricsSearch
        self.spotify = spotify
        self.videoSearch = videoSearch
        let saved = defaults.string(forKey: Self.formatKey)
        format = saved.flatMap(MediaFormat.init) ?? .m4a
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
                if SpotifyLink.isSpotify(lookup.link) { await readSpotify(lookup) } else { await read(lookup) }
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
        if let existing = unfinishedItem(for: video.id) { return existing }
        let item = DownloadItem(video)
        items.append(item)
        return item
    }

    /// 同じ曲で、まだ済んでいないもの。済んだものは、一覧から消す。
    private func unfinishedItem(for key: String) -> DownloadItem? {
        items.removeAll { $0.key == key && $0.finished != nil }
        return items.first { $0.key == key }
    }

    func cancel(_ lookup: LinkLookup) {
        lookup.task?.cancel()
        // まだ始めていないものは、取り消すタスクがない
        if lookup.task == nil { lookups.removeAll { $0 === lookup } }
    }

    // MARK: - Spotify の曲

    /// Spotify のリンクの曲を一覧に加えて、音を取る動画を YouTube で探す。
    private func readSpotify(_ lookup: LinkLookup) async {
        do {
            let (songs, totalCount) = try await spotify.songs(of: lookup.link)
            guard !songs.isEmpty else { throw FileProblem(name: "Spotify", reason: "曲が見つかりませんでした。") }
            var added: [DownloadItem] = []
            for song in songs {
                if let existing = unfinishedItem(for: DownloadItem.key(of: song)) {
                    lookup.found.insert(existing.id)
                } else {
                    let item = DownloadItem(song)
                    items.append(item)
                    added.append(item)
                    lookup.found.insert(item.id)
                }
            }
            if selection.isEmpty, songs.count == 1 { selection = lookup.found }
            lookup.totalCount = added.count
            lookup.searchedCount = 0
            let problems = await searchVideos(for: added, in: lookup)
            guard !Task.isCancelled else {
                items.removeAll { item in
                    if case .searching = item.state { added.contains { $0 === item } } else { false }
                }
                return
            }
            showSpotifyReport(on: added, readCount: songs.count, totalCount: totalCount, problems: problems)
        } catch {
            guard !Task.isCancelled else { return }
            let message = "\(explanation(of: error))\n\(lookup.link)"
            queue.show(WorkReport(title: "Spotify のリンクを読み取れませんでした", message: message, isWarning: true))
        }
    }

    private func searchVideos(for items: [DownloadItem], in lookup: LinkLookup) async -> [FileProblem] {
        await withTaskGroup(of: [FileProblem].self) { group in
            var problems: [FileProblem] = []
            for (index, item) in items.enumerated() {
                if index >= Self.maxSearchCount, let found = await group.next() { problems += found }
                guard !Task.isCancelled else { break }
                group.addTask {
                    let found = await self.searchVideo(for: item)
                    await self.countSearch(in: lookup)
                    return found
                }
            }
            for await found in group { problems += found }
            return problems
        }
    }

    private func countSearch(in lookup: LinkLookup) {
        lookup.searchedCount = (lookup.searchedCount ?? 0) + 1
    }

    /// 足りない情報を Spotify で調べてから、音を取る動画を探す。取り消されたら、探している途中のままにする。
    private func searchVideo(for item: DownloadItem) async -> [FileProblem] {
        guard let song = item.spotify else { return [] }
        var problems: [FileProblem] = []
        if song.needsDetails {
            do {
                let detailed = try await spotify.addingDetails(to: song)
                item.spotify = detailed
                // 調べている間に入力されたものは、そのまま残す
                for tag in [\SongTags.album, \.track, \.year] where item.tags[keyPath: tag].isEmpty {
                    item.tags[keyPath: tag] = detailed.tags[keyPath: tag]
                }
            } catch {
                problems.append(FileProblem(
                    name: song.tags.title, reason: "アルバム名などを調べられませんでした。\(explanation(of: error))"
                ))
            }
        }
        do {
            let result = try await videoSearch.find(item.tags, duration: song.duration, with: tools())
            item.candidates = result.candidates
            item.video = result.best
            item.state = result.best == nil ? .undecided : .ready
        } catch {
            guard !Task.isCancelled else { return [] }
            item.state = .undecided
            problems.append(FileProblem(name: song.tags.title, reason: "YouTube で探せませんでした。\(explanation(of: error))"))
        }
        return problems
    }

    private func showSpotifyReport(on added: [DownloadItem], readCount: Int, totalCount: Int, problems: [FileProblem]) {
        let undecided = added.count { if case .undecided = $0.state { true } else { false } }
        var notes: [String] = []
        if totalCount > readCount {
            notes.append("このプレイリストには \(totalCount) 曲ありますが、Spotify から読み取れるのは、最初の \(readCount) 曲だけです。")
        }
        if undecided > 0 {
            notes.append("\(undecided) 曲は、合う動画がはっきりしませんでした。「確認」を押して、音を取る動画を選んでください。")
        }
        guard !notes.isEmpty || !problems.isEmpty else { return }
        queue.show(WorkReport(
            title: "Spotify の \(added.count) 曲を一覧に加えました", message: notes.isEmpty ? nil : notes.joined(separator: "\n"),
            problems: problems, isWarning: totalCount > readCount || !problems.isEmpty
        ))
    }

    /// 音を取る動画を、いまの曲名などで探し直す。
    func searchAgain(for item: DownloadItem) {
        guard item.spotify != nil, item.canChooseVideo else { return }
        item.state = .searching
        Task {
            let problems = await searchVideo(for: item)
            guard !problems.isEmpty else { return }
            queue.show(WorkReport(title: "探し直せませんでした", problems: problems, isWarning: true))
        }
    }

    /// 音を取る動画を決める。
    func choose(_ video: VideoInfo, for item: DownloadItem) {
        guard item.canChooseVideo else { return }
        item.video = video
        item.state = .ready
    }

    /// 音を取る動画を、リンクで決める。
    func choose(_ link: URL, for item: DownloadItem) {
        guard item.canChooseVideo else { return }
        let previous = item.state
        item.state = .searching
        let tools = tools()
        Task {
            let (videos, continuation) = AsyncStream.makeStream(of: VideoInfo.self)
            let reading = Task { try await LinkReader.read(link, with: tools, found: continuation) }
            // 再生リストのリンクなら、最初の動画だけを使う
            var iterator = videos.makeAsyncIterator()
            let video = await iterator.next()
            if let video {
                reading.cancel()
                item.candidates.removeAll { $0.id == video.id }
                item.candidates.insert(video, at: 0)
                item.video = video
                item.state = .ready
            } else {
                item.state = previous
                var reason = "曲が見つかりませんでした。"
                do {
                    if let problem = try await reading.value.first { reason = problem.reason }
                } catch {
                    reason = explanation(of: error)
                }
                queue.show(WorkReport(title: "このリンクは使えません", message: "\(reason)\n\(link)", isWarning: true))
            }
        }
    }

    // MARK: - ダウンロード

    /// ダウンロードして、ライブラリに置く。
    func start(_ items: [DownloadItem]) {
        var items = items.filter(\.canStart)
        let format = format
        if format.isVideo, items.contains(where: { $0.spotify != nil }) {
            items.removeAll { $0.spotify != nil }
            queue.show(WorkReport(
                title: "Spotify のリンクからは、動画を取り込めません",
                message: "形式で M4A か MP3 を選ぶと、曲として取り込めます。", isWarning: true
            ))
        }
        guard !items.isEmpty else { return }
        for item in items {
            item.tags = item.tags.trimmed
            if item.tags.title.isEmpty { item.tags.title = item.spotify?.tags.title ?? item.video?.title ?? "" }
            item.videoTitle = item.videoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.videoTitle.isEmpty { item.videoTitle = item.video?.title ?? "" }
        }
        let place = library.browser.place
        var downloads = items.compactMap { item in
            item.video.map { video in
                let tags = format.isVideo ? SongTags(title: item.videoTitle) : item.tags
                return (item, MediaDownload(video: video, tags: tags, format: format, library: place, cover: item.spotify?.cover))
            }
        }
        Task {
            let existing = downloads.filter { FileItem(url: $0.1.destination) != nil }.map(\.0.id)
            var replaceable: Set<DownloadItem.ID> = []
            if !existing.isEmpty {
                let answer = await ask(
                    "同じ名前の\(format.noun)が、ライブラリに \(format.number(existing.count))あります",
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
            queue.add("\(format.noun)をダウンロードしています") { [self, downloads, replaceable] work in
                await run(downloads, as: format, replacing: replaceable, in: work)
            }
        }
    }

    /// - Parameter replaceable: 同じ名前のファイルを置き換えてよい曲。
    private func run(
        _ downloads: [(DownloadItem, MediaDownload)], as format: MediaFormat, replacing replaceable: Set<DownloadItem.ID>, in work: Work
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
            work.detail = "\(index + 1) / \(format.number(downloads.count))・\(download.tags.title)"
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
        return report(
            on: format, doneCount: placed.count, lyricsCount: lyricsCount, problems: problems, isCancelled: Task.isCancelled
        )
    }

    private func report(
        on format: MediaFormat, doneCount: Int, lyricsCount: Int, problems: [FileProblem], isCancelled: Bool
    ) -> WorkReport {
        guard isCancelled || !problems.isEmpty else {
            return WorkReport(
                title: "\(format.counted(doneCount))をダウンロードしました",
                message: lyricsCount > 0 ? "\(lyricsCount) 曲は、歌詞も見つかりました。" : nil
            )
        }
        return WorkReport(
            title: isCancelled ? "ダウンロードを中止しました" : "\(format.counted(problems.count))をダウンロードできませんでした",
            message: doneCount > 0 ? "\(format.number(doneCount))はダウンロードできています。" : nil,
            problems: problems, isWarning: !problems.isEmpty
        )
    }

    // MARK: - 済んだもの

    /// ダウンロードした曲や動画を、ジャケットと一緒に、同じ階層にコピーする。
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
        let ids = Set(removed.filter { $0.canEdit || $0.finished != nil }.map(\.id))
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }
}
