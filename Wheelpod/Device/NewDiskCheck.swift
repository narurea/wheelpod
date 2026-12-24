import AppKit
import DiskArbitration
import IOKit

/// ディスクがつながるたびに、macOS から短い間だけ動かされて、iPod だったら Wheelpod を開く。
nonisolated enum NewDiskCheck {
    /// アプリの本体に渡すと、画面を出さずに、この確認だけをして終わる。
    static let argument = "--check-new-disks"
    static let seenKey = "seenDisks"

    static func run() {
        let disks = newDisks(in: connectedDisks())
        let isOpen = NSRunningApplication.runningApplications(withBundleIdentifier: AutoOpen.appIdentifier)
            .contains { $0.processIdentifier != getpid() }
        guard !isOpen, disks.contains(where: { Device(volume: $0)?.rockbox != nil }) else { return }
        // このプロセスを `open` に置き換える。待つ必要がなく、開いたアプリはこのプロセスとは別に動く
        var arguments = ["open", Bundle.main.bundlePath].map { strdup($0) } + [nil]
        execv("/usr/bin/open", &arguments)
    }

    /// 前に確かめたときにはなかったディスク。
    ///
    /// つないだままの iPod に、ほかのディスクをつないだときまで反応すると、閉じたアプリが勝手に開いてしまう。
    /// - Parameter connected: いまつながっているディスク。キーは、つなぐたびに変わる番号。
    static func newDisks(in connected: [UInt64: URL], defaults: UserDefaults = .standard) -> [URL] {
        let seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        defaults.set(connected.keys.map { String($0) }, forKey: seenKey)
        return connected.filter { !seen.contains(String($0.key)) }.map(\.value)
    }

    /// いまつながっているディスク。中のファイルは読まないので、アクセスの許可は求められない。
    static func connectedDisks() -> [UInt64: URL] {
        guard let session = DASessionCreate(nil) else { return [:] }
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes)
        var disks: [UInt64: URL] = [:]
        for volume in volumes ?? [] {
            guard let disk = DADiskCreateFromVolumePath(nil, session, volume as CFURL) else { continue }
            let media = DADiskCopyIOMedia(disk)
            // ネットワークのディスクなど
            guard media != 0 else { continue }
            defer { IOObjectRelease(media) }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS { disks[id] = volume }
        }
        return disks
    }
}
