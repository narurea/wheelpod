import Foundation

/// 曲か動画1つのダウンロード。
nonisolated struct MediaDownload: Sendable {
    let video: VideoInfo
    /// 曲名など。動画では、題名だけを使う。
    let tags: SongTags
    let format: MediaFormat
    let library: Place
    /// 動画の画像の代わりに付けるジャケット。
    var cover: URL?

    /// できた曲や動画を置く場所。
    var destination: URL {
        format.isVideo
            ? library.videoFolder.appending(component: tags.videoFileName(withExtension: format.fileExtension))
            : tags.location(withExtension: format.fileExtension).reduce(library.musicFolder) { $0.appending(component: $1) }
    }

    /// アルバムのフォルダに置くジャケット。アルバム名がないときと、動画では `nil`。
    var folderCover: URL? {
        tags.album.isEmpty || format.isVideo ? nil : destination.deletingLastPathComponent().appending(component: "cover.jpg")
    }

    /// ダウンロードして、曲名などとジャケットを付け、ライブラリに置く。
    ///
    /// 途中で止まっても壊れたファイルを残さないように、別のフォルダで最後まで仕上げてから、本来の場所に移す。
    /// - Parameter updates: ダウンロードがどこまで進んだか（0〜1）を渡す先。分からない間は `nil` を渡す。
    /// - Returns: 歌詞も見つかったか。
    @concurrent
    func run(
        with tools: Toolbox, lyricsSearch: LyricsSearch, replacingExisting: Bool,
        progress updates: AsyncStream<Double?>.Continuation
    ) async throws -> Bool {
        defer { updates.finish() }
        async let foundLyrics = findLyrics(with: lyricsSearch)
        async let ownCover = downloadCover()
        try library.prepare()
        // 移すだけで済むように、ライブラリと同じディスクに作る
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: library.root, create: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }

        let codec = try await download(to: folder, with: tools, progress: updates)
        updates.yield(nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        if format.isVideo {
            try await finishVideo(files, codec: codec, in: folder, with: tools, replacingExisting: replacingExisting)
            return false
        }
        guard let audio = files.first(where: { $0.hasPrefix("audio.") }) else {
            throw FileProblem(name: tags.title, reason: "音声をダウンロードできませんでした。")
        }
        let cover = folder.appending(component: "cover.jpg")
        var coverData = await ownCover
        if coverData == nil, let thumbnail = files.first(where: { $0.hasPrefix("thumbnail.") }) {
            coverData = Artwork.squareJPEG(from: folder.appending(component: thumbnail))
        }
        try coverData?.write(to: cover)

        let song = folder.appending(component: "song." + format.fileExtension)
        let arguments = finishingArguments(
            audio: audio, codec: codec, cover: coverData == nil ? nil : cover.lastPathComponent, output: song.lastPathComponent
        )
        do {
            try await ToolRun.run(tools.ffmpeg, arguments, in: folder)
        } catch let failure as ToolRun.Failure {
            throw FileProblem(name: tags.title, reason: "音声を変換できませんでした。\(failure.lastLine)")
        }
        let lyrics = await foundLyrics
        try place(song, cover: coverData == nil ? nil : cover, replacingExisting: replacingExisting)
        // 歌詞だけを置けなくても、曲は使える
        if let lyrics { try? await LyricsFile.save(lyrics, for: destination, in: library) }
        return lyrics != nil
    }

    /// 別々に届いた映像と音声を1つのファイルにまとめて、ライブラリに置く。映像は変換しない。
    private func finishVideo(
        _ files: [String], codec: String, in folder: URL, with tools: Toolbox, replacingExisting: Bool
    ) async throws {
        let picture = files.first { $0.hasPrefix("video.") }
        let sound = files.first { $0.hasPrefix("audio.") }
        // 映像か音声かが分からないものは「audio」になっている
        guard let main = picture ?? sound else {
            throw FileProblem(name: tags.title, reason: "動画をダウンロードできませんでした。")
        }
        let result = folder.appending(component: "result." + format.fileExtension)
        var arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-i", main]
        if picture != nil, let sound {
            arguments += ["-i", sound, "-map", "0:V:0", "-map", "1:a:0"]
        } else {
            arguments += ["-map", "0:V:0", "-map", "0:a:0?"]
        }
        arguments += ["-c:v", "copy"] + format.conversion(from: codec) + ["-map_metadata", "-1", "-metadata", "title=\(tags.title)"]
        arguments += ["-movflags", "+faststart", "-f", "mp4", result.lastPathComponent]
        do {
            try await ToolRun.run(tools.ffmpeg, arguments, in: folder)
        } catch let failure as ToolRun.Failure {
            throw FileProblem(name: tags.title, reason: "動画のファイルを作れませんでした。\(failure.lastLine)")
        }
        try place(result, cover: nil, replacingExisting: replacingExisting)
    }

    /// `cover` を取得する。取得できなければ `nil`。
    private func downloadCover() async -> Data? {
        guard !format.isVideo, let cover,
              let (data, status, _) = try? await URLSession.shared.patientData(for: URLRequest(url: cover, timeoutInterval: 20)),
              status == 200
        else { return nil }
        return Artwork.squareJPEG(fromPhoto: data)
    }

    /// 歌詞を探す。見つからないときや、もうあるときは `nil`。
    private func findLyrics(with search: LyricsSearch) async -> Lyrics? {
        guard !format.isVideo, LyricsFile.files(of: destination).isEmpty else { return nil }
        return try? await search.find(tags, duration: video.duration)
    }

    /// 音声を「audio.拡張子」に、映像を「video.拡張子」に、画像を「thumbnail.拡張子」に保存する。
    /// - Returns: 音声の種類。
    private func download(
        to folder: URL, with tools: Toolbox, progress updates: AsyncStream<Double?>.Continuation
    ) async throws -> String {
        let info = folder.appending(component: "info.json")
        try video.json.write(to: info)
        var codec = ""
        let arguments = [
            "--load-info-json", info.lastPathComponent,
            "--format", format.source, "--fixup", "never",
            "--output", format.isVideo ? "%(height&video|audio)s.%(ext)s" : "audio.%(ext)s",
            "--quiet", "--progress", "--newline", "--progress-template",
            "download:progress %(progress.downloaded_bytes)s %(progress.total_bytes,progress.total_bytes_estimate)s"
                + " %(info.vcodec)s %(info.acodec)s",
            "--print", "after_move:codec %(acodec)s",
        ] + (format.isVideo ? [] : ["--write-thumbnail", "--output", "thumbnail:thumbnail.%(ext)s"])
        do {
            try await tools.runYTDLP(arguments, in: folder) { line in
                let words = String(decoding: line, as: UTF8.self).split(separator: " ")
                switch words.first {
                case "progress" where words.count == 5:
                    guard let done = Double(words[1]), let total = Double(words[2]), total > 0 else { return }
                    let fraction = min(1, done / total)
                    // 動画では、映像のあとに音声が届くことがある。大きさは、ほとんどが映像
                    switch (format.isVideo, words[3], words[4]) {
                    case (true, "none", _): updates.yield(0.9 + fraction * 0.1)
                    case (true, _, "none"): updates.yield(fraction * 0.9)
                    default: updates.yield(fraction)
                    }
                // 映像だけのファイルでは「none」になる
                case "codec" where words.count == 2 && words[1] != "none":
                    codec = String(words[1])
                default:
                    break
                }
            }
        } catch let failure as ToolRun.Failure {
            let problems = FileProblem.all(inYTDLPLog: failure.log)
            throw FileProblem(name: tags.title, reason: problems[0].reason)
        }
        return codec
    }

    /// 曲名などとジャケットを付けて、1つのファイルにまとめるための、ffmpeg の引数。
    private func finishingArguments(audio: String, codec: String, cover: String?, output: String) -> [String] {
        var arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-i", audio]
        if let cover {
            arguments += ["-i", cover, "-map", "0:a:0", "-map", "1:v:0", "-c:v", "copy", "-disposition:v:0", "attached_pic"]
        } else {
            arguments += ["-map", "0:a:0"]
        }
        arguments += format.conversion(from: codec)
        // 元のファイルに付いている情報は、動画の題名などなので引き継がない
        arguments += ["-map_metadata", "-1", "-map_chapters", "-1"]
        let metadata = [
            ("title", tags.title), ("artist", tags.artist), ("album", tags.album),
            ("album_artist", tags.groupingArtist), ("track", tags.track), ("date", tags.year),
        ]
        for (key, value) in metadata where !value.isEmpty {
            arguments += ["-metadata", "\(key)=\(value)"]
        }
        switch format {
        case .m4a: arguments += ["-movflags", "+faststart", "-f", "ipod"]
        case .mp3At320, .mp3At192, .mp3At128: arguments += ["-id3v2_version", "3", "-f", "mp3"]
        case .mp4: break
        }
        // MP3 では、これが画像の種類（表のジャケット）になる
        if cover != nil { arguments += ["-metadata:s:v:0", "comment=Cover (front)"] }
        return arguments + [output]
    }

    private func place(_ song: URL, cover: URL?, replacingExisting: Bool) throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if FileItem(url: destination) != nil {
            guard replacingExisting else {
                throw FileProblem(name: tags.title, reason: "ライブラリに、同じ名前の\(format.noun)があります。")
            }
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
        }
        try library.rename(song, to: destination)
        // Rockbox 4.0 の PictureFlow は、曲に埋め込んだ画像を使えない
        if let cover, let folderCover, FileItem(url: folderCover) == nil {
            try library.rename(cover, to: folderCover)
        }
    }
}
