import AppKit
import MediaPlayer

/// キーボードの再生ボタンや、コントロールセンターの「再生中」とのやり取り。
final class NowPlaying {
    private let player: Player

    init(player: Player) {
        self.player = player
        let center = MPRemoteCommandCenter.shared()
        respond(to: center.playCommand) { if !$0.isPlaying { $0.toggle() } }
        respond(to: center.pauseCommand) { if $0.isPlaying { $0.toggle() } }
        respond(to: center.togglePlayPauseCommand) { $0.toggle() }
        respond(to: center.nextTrackCommand) { $0.next() }
        respond(to: center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { @Sendable event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in player.seek(to: seconds) }
            return .success
        }
        player.onChange = { [weak self] in self?.update() }
    }

    private func respond(to command: MPRemoteCommand, with action: @escaping @MainActor @Sendable (Player) -> Void) {
        command.addTarget { @Sendable [player] _ in
            Task { @MainActor in action(player) }
            return .success
        }
    }

    private func update() {
        let center = MPNowPlayingInfoCenter.default()
        guard let song = player.song else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        let info = player.info
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: info?.title(for: song) ?? song.name,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.time,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        values[MPMediaItemPropertyArtist] = info?.tags.artist
        values[MPMediaItemPropertyAlbumTitle] = info?.tags.album
        values[MPMediaItemPropertyPlaybackDuration] = info?.duration
        values[MPMediaItemPropertyArtwork] = info?.artwork.flatMap(Self.artwork)
        center.nowPlayingInfo = values
        center.playbackState = player.isPlaying ? .playing : .paused
    }

    /// 画像は、メインスレッドの外から求められる。
    nonisolated private static func artwork(from data: Data) -> MPMediaItemArtwork? {
        guard let size = NSImage(data: data)?.size else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { @Sendable _ in NSImage(data: data) ?? NSImage() }
    }
}
