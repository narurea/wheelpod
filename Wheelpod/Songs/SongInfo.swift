import AVFoundation

/// 曲のファイルから読み取った情報。
nonisolated struct SongInfo: Sendable {
    var tags = SongTags()
    var genre = ""
    /// 長さ（秒）。分からなければ `nil`。
    var duration: Double?
    /// 音声の形式。「AAC・128 kbps・44.1 kHz」など。
    var format: String
    /// 曲のファイルに入っているジャケット。
    var embeddedArtwork: Data?
    /// 同じフォルダに置いてあるジャケット。
    var folderArtwork: Data?

    var artwork: Data? { embeddedArtwork ?? folderArtwork }

    /// 曲名。入っていなければ、ファイルの名前。
    func title(for file: FileItem) -> String {
        tags.title.isEmpty ? file.name : tags.title
    }

    private static let codecNames: [AudioFormatID: String] = [
        kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEG4AAC_HE: "HE-AAC", kAudioFormatMPEGLayer3: "MP3",
        kAudioFormatAppleLossless: "Apple ロスレス", kAudioFormatFLAC: "FLAC", kAudioFormatLinearPCM: "PCM（無圧縮）",
        kAudioFormatOpus: "Opus",
    ]

    /// - Returns: 曲として読めなければ `nil`。
    @concurrent
    static func read(from file: URL) async -> SongInfo? {
        let asset = AVURLAsset(url: file)
        guard let (tracks, metadata, duration) = try? await asset.load(.tracks, .metadata, .duration),
              let track = tracks.first(where: { $0.mediaType == .audio }),
              let (descriptions, dataRate) = try? await track.load(.formatDescriptions, .estimatedDataRate)
        else { return nil }

        let items = Metadata(items: metadata)
        var format: [String] = []
        if let sound = descriptions.first.flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }) {
            format.append(codecNames[sound.mFormatID] ?? file.pathExtension.uppercased())
            if dataRate > 0, dataRate.isFinite { format.append("\(Int((dataRate / 1000).rounded())) kbps") }
            format.append("\((sound.mSampleRate / 1000).formatted()) kHz")
        }
        return SongInfo(
            tags: await items.tags, genre: await items.text(.iTunesMetadataUserGenre, .id3MetadataContentType),
            duration: duration.seconds.isFinite ? duration.seconds : nil, format: format.joined(separator: "・"),
            embeddedArtwork: try? await items.first(.commonIdentifierArtwork)?.load(.dataValue), folderArtwork: folderArtwork(for: file)
        )
    }

    /// 曲名などだけを、`read` よりも速く読む。
    @concurrent
    static func tags(of file: URL) async -> SongTags? {
        guard let metadata = try? await AVURLAsset(url: file).load(.metadata) else { return nil }
        return await Metadata(items: metadata).tags
    }

    /// 曲に埋め込まれていないときに、Rockbox が使う画像。
    private static func folderArtwork(for file: URL) -> Data? {
        ["cover.jpg", "folder.jpg"].lazy
            .compactMap { try? Data(contentsOf: file.deletingLastPathComponent().appending(component: $0)) }
            .first
    }
}

/// 曲のファイルに入っている項目。
nonisolated private struct Metadata {
    let items: [AVMetadataItem]

    /// 最初に見つかったもの。
    func first(_ identifiers: AVMetadataIdentifier...) -> AVMetadataItem? {
        first(identifiers)
    }

    private func first(_ identifiers: [AVMetadataIdentifier]) -> AVMetadataItem? {
        identifiers.lazy
            .compactMap { AVMetadataItem.metadataItems(from: items, filteredByIdentifier: $0).first }
            .first
    }

    func text(_ identifiers: AVMetadataIdentifier...) async -> String {
        (try? await first(identifiers)?.load(.stringValue)) ?? ""
    }

    var tags: SongTags {
        get async {
            var tags = SongTags()
            tags.title = await text(.commonIdentifierTitle)
            tags.artist = await text(.commonIdentifierArtist)
            tags.album = await text(.commonIdentifierAlbumName)
            tags.albumArtist = await text(.iTunesMetadataAlbumArtist, .id3MetadataBand)
            let date = await text(
                .iTunesMetadataReleaseDate, .id3MetadataRecordingTime, .id3MetadataYear, .commonIdentifierCreationDate
            )
            tags.year = String(date.prefix(4))
            if let data = try? await first(.iTunesMetadataTrackNumber)?.load(.dataValue), data.count >= 4 {
                // M4A では、2バイトずつの数が並んでいて、2つ目がトラック番号
                let number = data.dropFirst(2).prefix(2).reduce(0) { $0 << 8 | Int($1) }
                tags.track = number > 0 ? "\(number)" : ""
            } else {
                tags.track = await text(.id3MetadataTrackNumber)
            }
            return tags
        }
    }
}
