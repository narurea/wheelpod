import Foundation

/// 動画1つを、Rockbox で再生できる形式（MPEG-2）に変換すること。
nonisolated struct VideoConversion: Sendable {
    static let fileExtension = "mpg"

    private static let videoBitRate = 1_000_000
    private static let soundBitRate = 192_000

    /// 長さ（秒）。分からなければ `nil`。
    var duration: Double?

    /// 変換したあとの大きさの見込み。
    var estimatedSize: Int64 {
        // まとめるための情報が、少し加わる
        Int64((duration ?? 0) * Double(Self.videoBitRate + Self.soundBitRate) / 8 * 1.03)
    }

    /// iPod の画面に収まる大きさ。Rockbox は拡大や縮小をしないので、収まる中でいちばん大きくする。
    ///
    /// - コマ数は、1秒に30コマまで。iPod では間に合わないので、60コマなら1つおきにする。
    ///   Rockbox は、標準の値でないと速さを正しく計算できないことがあるので、いちばん近い値に上げる
    /// - Rockbox は、色を BT.601 として表示する。HDR の動画（iPhone など）は、色の範囲だけを戻す。
    ///   明るさも変換すると、明るいところが白くつぶれる
    private static let filter = """
        fps='st(0,source_fps/ceil(source_fps/30.5));\
        if(lt(ld(0),23.99),24000/1001,if(lt(ld(0),24.01),24,if(lt(ld(0),25.01),25,if(lt(ld(0),29.98),30000/1001,30))))',\
        scale=w='2*round(min(320,240*dar)/2)':h='2*round(min(240,320/dar)/2)',\
        scale=out_color_matrix=bt601:out_range=tv:out_primaries=bt709,setsar=1,format=yuv420p
        """

    /// `file` の長さを調べる。
    @concurrent
    static func measuring(_ file: URL, with ffmpeg: URL) async throws -> VideoConversion {
        do {
            // 出力を指定しないと、入力の情報だけをエラー出力に書いて、失敗で終わる
            try await ToolRun.run(ffmpeg, ["-nostdin", "-hide_banner", "-i", file.path], in: .temporaryDirectory)
        } catch let failure as ToolRun.Failure {
            if let match = failure.log.firstMatch(of: /Duration: (\d+):(\d+):(\d+(?:\.\d+)?)/),
               let hours = Double(match.1), let minutes = Double(match.2), let seconds = Double(match.3)
            {
                return VideoConversion(duration: (hours * 60 + minutes) * 60 + seconds)
            }
        }
        return VideoConversion(duration: nil)
    }

    /// `video` を変換して、`folder` に置く。
    ///
    /// 次のコピーで同じものかを見分けられるように、変更日は元の動画にそろえる。
    /// - Parameter onProgress: どこまで進んだか（0〜1）を渡す先。
    func run(
        _ video: FileItem, in folder: URL, with ffmpeg: URL, onProgress: @Sendable (Double) -> Void
    ) async throws -> FileItem {
        let output = folder.appending(component: "video." + Self.fileExtension)
        try? FileManager.default.removeItem(at: output)
        let arguments = [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1",
            "-i", video.url.path,
            // 動画の代わりに付いている画像は除く。音はなくてもよい
            "-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "-1", "-map_chapters", "-1",
            "-vf", Self.filter,
            "-c:v", "mpeg2video", "-b:v", "\(Self.videoBitRate)", "-maxrate", "\(Self.videoBitRate * 2)", "-bufsize", "1M",
            "-c:a", "mp2", "-b:a", "\(Self.soundBitRate)", "-ar", "44100", "-ac", "2",
            "-f", "mpeg", output.path,
        ]
        do {
            try await ToolRun.run(ffmpeg, arguments, in: folder) { line in
                let words = String(decoding: line, as: UTF8.self).split(separator: "=")
                guard let duration, duration > 0, words.count == 2, words[0] == "out_time_us", let time = Double(words[1])
                else { return }
                onProgress(min(1, max(0, time / 1_000_000 / duration)))
            }
        } catch let failure as ToolRun.Failure {
            if let match = failure.log.firstMatch(of: /no decoder found for: (\w+)/) {
                throw FileProblem(name: video.name, reason: "この動画の圧縮形式（\(match.1)）は、iPod 用に変換できません。")
            }
            throw FileProblem(name: video.name, reason: "iPod 用に変換できませんでした。\(failure.lastLine)")
        }
        try FileManager.default.setAttributes([.modificationDate: video.modified], ofItemAtPath: output.path)
        guard let converted = FileItem(url: output) else {
            throw FileProblem(name: video.name, reason: "iPod 用に変換できませんでした。")
        }
        return converted
    }
}
