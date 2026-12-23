import Foundation
import Testing

struct DeviceTests {
    private let info = "Target: ipodvideo\nTarget id: 15\nVersion: 4.0\nBinary: rockbox.ipod\n"

    @Test func rockboxInfoを読み取る() {
        let rockbox = Rockbox(info: info)
        #expect(rockbox.modelName == "iPod（第5世代）")
        #expect(rockbox.version == "4.0")
        #expect(Rockbox(info: "").modelName == "機種不明")
        #expect(Rockbox(info: "Target: xduoox3").modelName == "xduoox3")
    }

    @Test func FAT32でないディスクはiPodとみなさない() {
        #expect(Device(volume: URL(filePath: "/")) == nil)
    }

    @Test(.enabled(if: testVolume != nil))
    func RockboxのあるFAT32をiPodとみなす() throws {
        let volume = try #require(testVolume)
        #expect(Device(volume: volume) == nil)

        // もとからあるときは、消さないように、ここで失敗させる
        let folder = volume.appending(component: ".rockbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(Device(volume: volume)?.rockbox?.modelName == "機種不明")

        try Data(info.utf8).write(to: folder.appending(component: "rockbox-info.txt"))
        let device = try #require(Device(volume: volume))
        #expect(device.rockbox == Rockbox(info: info))
        #expect(device.capacity > device.available)

        let place = Place(kind: .device, root: device.url)
        #expect(place.components(of: volume.appending(path: "Music/a.mp3")) == ["Music", "a.mp3"])
    }
}
