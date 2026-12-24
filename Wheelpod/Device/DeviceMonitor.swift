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

    fileprivate init(info: Device, browser: FileBrowser) {
        id = info.url
        self.info = info
        self.browser = browser
    }
}

/// iPod がつながったり外れたりするのを見張る。
@Observable
final class DeviceMonitor {
    private(set) var devices: [ConnectedDevice] = []

    private let work: WorkQueue
    private let find: @Sendable () -> [Device]
    @ObservationIgnored private var observation: AnyCancellable?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// - Parameter find: つながっている iPod を探す。
    init(work: WorkQueue, find: @escaping @Sendable () -> [Device] = Device.connected) {
        self.work = work
        self.find = find
        let center = NSWorkspace.shared.notificationCenter
        observation = Publishers.MergeMany(
            [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification]
                .map { center.publisher(for: $0) }
        )
        .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    /// 空き容量なども含めて、つながっている iPod を調べ直す。
    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            let found = await Self.findDevices(with: find)
            guard !Task.isCancelled else { return }
            devices = found.map { info in
                guard let device = devices.first(where: { $0.id == info.url }) else { return connect(info) }
                device.info = info
                return device
            }
        }
    }

    private func connect(_ info: Device) -> ConnectedDevice {
        let browser = FileBrowser(place: Place(kind: .device, root: info.url), work: work)
        browser.onSizeChange = { [weak self] in self?.refresh() }
        return ConnectedDevice(info: info, browser: browser)
    }

    @concurrent
    private static func findDevices(with find: @Sendable () -> [Device]) async -> [Device] {
        find()
    }

    func eject(_ device: ConnectedDevice) async {
        device.isEjecting = true
        defer { device.isEjecting = false }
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
