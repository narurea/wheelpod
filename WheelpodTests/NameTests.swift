import Foundation
import Testing

struct NameTests {
    @Test(arguments: [
        ("AC/DC", "AC／DC"),
        ("What?", "What？"),
        ("a:b*c\"d<e>f|g\\h", "a／b＊c＂d＜e＞f｜g＼h"),
        ("m.o.v.e.", "m.o.v.e"),
        ("Vol. ", "Vol"),
        ("...", "_"),
        ("改行\nあり", "改行あり"),
        ("01 ふつうの名前.mp3", "01 ふつうの名前.mp3"),
    ])
    func iPodで使える名前に直す(name: String, expected: String) {
        #expect(PortableName.make(from: name) == expected)
    }

    @Test func 濁点の表し方をNFCにそろえる() {
        let decomposed = "が".decomposedStringWithCanonicalMapping
        #expect(Array(PortableName.make(from: decomposed).unicodeScalars) == Array("が".unicodeScalars))
    }

    @Test func パスの長さはNFCのバイト数で数える() {
        let device = Place(kind: .device, root: URL(filePath: "/Volumes/iPod/"))
        let limit = Place.maxRockboxPathLength - 1
        #expect(device.canOpen(device.root.appending(component: String(repeating: "a", count: limit))))
        #expect(!device.canOpen(device.root.appending(component: String(repeating: "a", count: limit + 1))))
        // 「が」は NFC で3バイト、NFD で6バイト
        let name = String(repeating: "が", count: limit / 3).decomposedStringWithCanonicalMapping
        #expect(device.canOpen(device.root.appending(component: name)))
    }

    @Test func 場所の中のパスを調べられる() {
        let place = Place(kind: .device, root: URL(filePath: "/Volumes/iPod/"))
        #expect(place.components(of: URL(filePath: "/Volumes/iPod/Music/a.mp3")) == ["Music", "a.mp3"])
        #expect(place.components(of: URL(filePath: "/Volumes/iPod")) == [])
        #expect(place.components(of: URL(filePath: "/Volumes/iPod 2/Music")) == nil)
    }
}
