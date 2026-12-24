import AVFoundation
import Combine
import Observation

/// 曲の再生。1曲ずつ流し、終わったら、次の曲へ進む。
@Observable
final class Player {
    /// 流している曲の、次か前の曲を探す。なければ `nil`。
    typealias Order = (_ song: FileItem, _ forward: Bool) async -> FileItem?

    /// これより長く流していたら、「前の曲」で、まず曲の頭に戻る。
    private static let restartTime = 3.0
    private static let volumeKey = "volume"

    /// 流している曲。一時停止している間も入っている。
    private(set) var song: FileItem?
    /// 読み込み終わるまでは `nil`。
    private(set) var info: SongInfo?
    private(set) var isPlaying = false
    /// 再生位置（秒）。
    private(set) var time = 0.0
    /// 再生できなかった理由。
    private(set) var problem: String?
    /// 0 から 1 まで。
    var volume: Double {
        didSet {
            defaults.set(volume, forKey: Self.volumeKey)
            applyVolume()
        }
    }

    /// 曲や、再生しているかどうか、再生位置を変えたときに呼ぶ。ふつうに流れている間は呼ばない。
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var order: Order?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [AnyCancellable] = []
    @ObservationIgnored private var infoTask: Task<Void, Never>?
    @ObservationIgnored private var skipTask: Task<Void, Never>?
    /// 曲を選び直した回数。前の曲から探していた「次の曲」を、あとから流さないようにする。
    @ObservationIgnored private var choice = 0
    @ObservationIgnored private var pendingSeeks = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.7
        applyVolume()
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.show(time.seconds) }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    private func applyVolume() {
        // 耳には、数字どおりよりも大きく聞こえるので、小さいところを細かく変えられるようにする
        player.volume = Float(volume * volume)
    }

    // MARK: - 操作

    /// 一覧の順に再生する。
    func play(_ song: FileItem, in place: Place) {
        play(song) { song, forward in await SongOrder.song(nextTo: song.url, in: place, forward: forward) }
    }

    func play(_ song: FileItem, order: @escaping Order) {
        choice += 1
        self.order = order
        start(song, isPlaying: true)
    }

    func toggle() {
        guard let song, let order else { return }
        if problem != nil { return play(song, order: order) }
        isPlaying.toggle()
        isPlaying ? player.play() : player.pause()
        onChange()
    }

    func seek(to seconds: Double) {
        guard song != nil, problem == nil else { return }
        time = seconds
        onChange()
        pendingSeeks += 1
        Task {
            await player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            pendingSeeks -= 1
        }
    }

    func next() {
        skip(forward: true)
    }

    func previous() {
        if time > Self.restartTime {
            seek(to: 0)
        } else {
            skip(forward: false)
        }
    }

    /// ファイルを閉じる。
    func stop() {
        choice += 1
        close()
        (song, order, info, problem) = (nil, nil, nil, nil)
        onChange()
    }

    /// `urls` か、その中にある曲を流していたら止める。消したり、iPod を取り出したりする前に呼ぶ。
    func stop(playing urls: [URL]) {
        guard let path = song?.url.path else { return }
        if urls.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) { stop() }
    }

    /// 流している曲の、曲名などが変わったときに呼ぶ。
    func refreshInfo(of file: URL) {
        if song?.url == file { loadInfo(of: file) }
    }

    // MARK: - 再生

    private func start(_ song: FileItem, isPlaying: Bool) {
        close()
        self.song = song
        self.isPlaying = isPlaying
        (info, problem) = (nil, nil)

        let item = AVPlayerItem(url: song.url)
        let center = NotificationCenter.default
        observations = [
            item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] status in
                if status == .failed { self?.fail() }
            },
            center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.fail() },
            center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.skip(forward: true) },
        ]
        player.replaceCurrentItem(with: item)
        if isPlaying { player.play() }
        loadInfo(of: song.url)
        onChange()
    }

    private func close() {
        observations = []
        infoTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        time = 0
    }

    private func fail() {
        close()
        problem = "この曲は再生できませんでした。"
        onChange()
    }

    private func loadInfo(of file: URL) {
        infoTask?.cancel()
        infoTask = Task {
            let info = await SongInfo.read(from: file)
            guard !Task.isCancelled else { return }
            self.info = info
            onChange()
        }
    }

    private func show(_ seconds: Double) {
        guard song != nil, pendingSeeks == 0, seconds.isFinite else { return }
        time = max(0, seconds)
    }

    /// 続けて押したときは、押した数だけ進む。
    private func skip(forward: Bool) {
        let choice = choice
        let earlier = skipTask
        skipTask = Task {
            await earlier?.value
            guard choice == self.choice, let song, let order else { return }
            let found = await order(song, forward)
            guard choice == self.choice else { return }
            if let found {
                start(found, isPlaying: isPlaying || problem != nil)
            } else {
                // 最後の曲が終わったら、頭に戻して止める
                if forward, isPlaying { toggle() }
                seek(to: 0)
            }
        }
    }
}
