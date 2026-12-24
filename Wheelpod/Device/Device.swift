import Foundation

/// つないだ iPod の情報。
nonisolated struct Device: Hashable, Sendable {
    let url: URL
    let name: String
    /// macOS のアクセス許可がなくて、中を読めなければ `nil`。
    let rockbox: Rockbox?
    let capacity: Int64
    let available: Int64
}

nonisolated extension Device {
    /// Rockbox の入った iPod でなければ `nil`。
    ///
    /// アクセス許可がまだ決まっていないと、macOS が確認の画面を出し、答えるまで戻らない。
    init?(volume: URL) {
        var volume = volume
        volume.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [
            .volumeTypeNameKey, .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        ]
        // Rockbox は FAT32 でしか動かない。関係のないディスクで許可を求めないように、先に形式を見る
        guard let values = try? volume.resourceValues(forKeys: keys), values.volumeTypeName == "msdos" else { return nil }

        let folder = volume.appending(component: ".rockbox")
        do {
            let info = try Data(contentsOf: folder.appending(component: "rockbox-info.txt"))
            rockbox = Rockbox(info: String(decoding: info, as: UTF8.self))
        } catch CocoaError.fileReadNoPermission {
            rockbox = nil
        } catch {
            guard FileItem(url: folder)?.isFolder == true else { return nil }
            rockbox = Rockbox(info: "")
        }
        url = URL(filePath: volume.path, directoryHint: .isDirectory)
        name = values.volumeName ?? volume.lastPathComponent
        capacity = Int64(values.volumeTotalCapacity ?? 0)
        available = Int64(values.volumeAvailableCapacity ?? 0)
    }

    /// いまつながっている iPod を探す。
    static func connected() -> [Device] {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes)
        return (volumes ?? []).compactMap(Device.init(volume:))
    }
}

/// iPod に入っている Rockbox。
nonisolated struct Rockbox: Hashable, Sendable {
    /// Rockbox での機種の名前。`ipodvideo` など。
    let target: String?
    let version: String?

    /// - Parameter info: `.rockbox/rockbox-info.txt` の中身。
    init(info: String) {
        var values: [String: String] = [:]
        for line in info.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[String(parts[0])] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        target = values["Target"]
        version = values["Version"]
    }

    private static let modelNames = [
        "ipod1g2g": "iPod（第1・第2世代）",
        "ipod3g": "iPod（第3世代）",
        "ipod4g": "iPod（第4世代）",
        "ipodcolor": "iPod photo",
        "ipodvideo": "iPod（第5世代）",
        "ipod6g": "iPod classic",
        "ipodmini1g": "iPod mini（第1世代）",
        "ipodmini2g": "iPod mini（第2世代）",
        "ipodnano1g": "iPod nano（第1世代）",
        "ipodnano2g": "iPod nano（第2世代）",
        "ipodnano3g": "iPod nano（第3世代）",
        "ipodnano4g": "iPod nano（第4世代）",
    ]

    var modelName: String {
        guard let target else { return "機種不明" }
        return Self.modelNames[target] ?? target
    }
}
