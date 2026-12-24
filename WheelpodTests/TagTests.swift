import Foundation
import Testing

struct TagTests {
    @Test(arguments: [
        ("YOASOBI「アイドル」 Official Music Video", "Ayase / YOASOBI", "アイドル", "YOASOBI"),
        ("Official髭男dism - Pretender［Official Video］", "Official髭男dism", "Pretender", "Official髭男dism"),
        ("米津玄師  MV「Lemon」", "Kenshi Yonezu  米津玄師", "Lemon", "米津玄師"),
        ("LiSA 『紅蓮華』 -MUSiC CLiP-", "LiSA Official YouTube", "紅蓮華", "LiSA"),
        ("back number - 「高嶺の花子さん」", "back number", "高嶺の花子さん", "back number"),
        ("千本桜 / 黒うさ feat. 初音ミク【公式】", "黒うさ", "千本桜", "黒うさ feat. 初音ミク"),
        ("Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)", "Rick Astley",
         "Never Gonna Give You Up", "Rick Astley"),
        ("LSD - Audio (Official Video) ft. Sia, Diplo, Labrinth", "LSDVEVO",
         "Audio ft. Sia, Diplo, Labrinth", "LSD"),
        ("Marigold (Live)", "あいみょん Official YouTube Channel", "Marigold (Live)", "あいみょん"),
        ("Burn Out", "The Cinematic Orchestra - Topic", "Burn Out", "The Cinematic Orchestra"),
        ("Official Video", "AdoVEVO", "Official Video", "Ado"),
    ])
    func 題名から曲名とアーティストを推測する(videoTitle: String, channel: String, title: String, artist: String) {
        let tags = SongTags(guessedFrom: videoTitle, channel: channel)
        #expect(tags.title == title)
        #expect(tags.artist == artist)
    }

    @Test func YouTubeMusicの曲は_付いている情報を使う() throws {
        let video = try #require(VideoInfo(json: Data("""
            {"id": "OtqTfy26tG0", "title": "Burn Out", "channel": "The Cinematic Orchestra", "duration": 614,
             "track": "Burn Out", "artists": ["The Cinematic Orchestra", "Alfa Mist"], "album": "Every Day",
             "release_date": "20020513", "release_year": 2023, "track_number": null, "live_status": "not_live",
             "thumbnail": "https://i.ytimg.com/vi/OtqTfy26tG0/maxresdefault.jpg",
             "playlist_id": "OLAK5uy_example", "playlist_title": "Album - Every Day", "playlist_index": 3, "playlist_count": 7}
            """.utf8)))
        #expect(video.guessedTags == SongTags(
            title: "Burn Out", artist: "The Cinematic Orchestra, Alfa Mist", album: "Every Day",
            albumArtist: "The Cinematic Orchestra", track: "3", year: "2002"
        ))
        #expect(video.duration == 614)
        #expect(video.playlistCount == 7)
        #expect(!video.isLive)
    }

    @Test func ふつうの再生リストの名前は_アルバム名にしない() throws {
        let video = try #require(VideoInfo(json: Data("""
            {"id": "a", "title": "曲", "uploader": "だれか", "playlist_id": "PLexample", "playlist_title": "作業用", "playlist_index": 3}
            """.utf8)))
        #expect(video.guessedTags == SongTags(title: "曲", artist: "だれか"))
    }

    @Test func 形の違う項目があっても読み取れる() throws {
        let video = try #require(VideoInfo(json: Data("""
            {"id": "a", "title": null, "duration": "3:20", "artists": "だれか", "track_number": "1", "live_status": "is_live"}
            """.utf8)))
        #expect(video.title == "a")
        #expect(video.duration == nil)
        #expect(video.isLive)
        #expect(VideoInfo(json: Data("[]".utf8)) == nil)
        #expect(VideoInfo(json: Data("途中で切れた".utf8)) == nil)
    }

    @Test func アーティストとアルバムのフォルダに置く() {
        var tags = SongTags(title: "夜に駆ける", artist: "YOASOBI", album: "THE BOOK", track: "3")
        #expect(tags.location(withExtension: "m4a") == ["YOASOBI", "THE BOOK", "03 夜に駆ける.m4a"])
        tags.track = "12/14"
        tags.albumArtist = "Various Artists"
        #expect(tags.location(withExtension: "mp3") == ["Various Artists", "THE BOOK", "12 夜に駆ける.mp3"])
        #expect(SongTags(title: "AC/DC?").location(withExtension: "m4a") == ["不明なアーティスト", "AC／DC？.m4a"])
        #expect(SongTags(title: "...", artist: ".ENDRECHERI.").location(withExtension: "m4a") == ["．ENDRECHERI", "．.m4a"])
    }

    @Test func 長い名前でもRockboxで開ける長さに収まる() throws {
        let long = String(repeating: "が", count: 300)
        let tags = SongTags(title: long, artist: long, album: long, track: "100")
        let device = Place(kind: .device, root: URL(filePath: "/Volumes/IPOD", directoryHint: .isDirectory))
        let song = tags.location(withExtension: "m4a").reduce(device.musicFolder) { $0.appending(component: $1) }
        #expect(device.canOpen(song))
        #expect(song.lastPathComponent.hasPrefix("100 が"))
        #expect(song.pathExtension == "m4a")
    }
}
