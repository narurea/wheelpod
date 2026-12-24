import AppKit
import Combine
import Observation

/// つないだ iPod 1台。
@Observable
final class ConnectedDevice: Identifiable {
    nonisolated let id: URL
    fileprivate(set) var info: Device
    fileprivate(set) var isEjecting = false
    let browser: FileBrowser
    let playlists: PlaylistLibrary

    fileprivate init(info: Device, browser: FileBrowser, playlists: PlaylistLibrary) {
        id = info.url
        self.info = info
        self.browser = browser
        self.playlists = playlists
    }
}

/// iPod がつながったり外れたりするのを見張る。
@Observable
final class DeviceMonitor {
    private(set) var devices: [ConnectedDevice] = []

    private let work: WorkQueue
    private let player: Player
    private let find: @Sendable () -> [Device]
    @ObservationIgnored private var observations: [AnyCancellable] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// - Parameter find: つながっている iPod を探す。
    init(work: WorkQueue, player: Player, find: @escaping @Sendable () -> [Device] = Device.connected) {
        self.work = work
        self.player = player
        self.find = find
        let center = NSWorkspace.shared.notificationCenter
        observations = [
            Publishers.MergeMany(
                [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification]
                    .map { center.publisher(for: $0) }
            )
            .sink { [weak self] _ in self?.refresh() },
            // Finder から取り出すときも、曲のファイルを閉じる
            center.publisher(for: NSWorkspace.willUnmountNotification).sink { notification in
                guard let volume = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
                player.stop(playing: [volume])
            },
        ]
        refresh()
    }

    /// 空き容量なども含めて、つながっている iPod を調べ直す。
    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            let found = await Self.findDevices(with: find)
            guard !Task.isCancelled else { return }
            // 急に抜かれた iPod の曲を、流したままにしない
            player.stop(playing: devices.map(\.id).filter { id in !found.contains { $0.url == id } })
            devices = found.map { info in
                guard let device = devices.first(where: { $0.id == info.url }) else { return connect(info) }
                device.info = info
                return device
            }
            // コピーや削除で、プレイリストの曲が見つかるようになったり、なくなったりする
            for device in devices where device.info.rockbox != nil { device.playlists.refresh() }
        }
    }

    private func connect(_ info: Device) -> ConnectedDevice {
        let browser = FileBrowser(place: Place(kind: .device, root: info.url), work: work, player: player)
        let playlists = PlaylistLibrary(browser: browser, work: work, player: player)
        browser.onSizeChange = { [weak self] in self?.refresh() }
        browser.onMove = { [weak playlists] in playlists?.update(moved: $0) }
        return ConnectedDevice(info: info, browser: browser, playlists: playlists)
    }

    @concurrent
    private static func findDevices(with find: @Sendable () -> [Device]) async -> [Device] {
        find()
    }

    func eject(_ device: ConnectedDevice) async {
        device.isEjecting = true
        defer { device.isEjecting = false }
        // 曲のファイルを開いたままだと、取り出せない
        player.stop(playing: [device.id])
        await device.playlists.finish()
        do {
            try await FileManager.default.unmountVolume(
                at: device.info.url, options: [.allPartitionsAndEjectDisk, .withoutUI]
            )
        } catch {
            let processID = (error as NSError).userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? pid_t
            let user = processID.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "ほかのアプリ"
            await ask(
                "「\(device.info.name)」を取り出せませんでした",
                "\(user)が使っています。開いているファイルを閉じてから、もう一度取り出してください。",
                buttons: ["OK"]
            )
        }
    }
}
