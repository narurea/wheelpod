import SwiftUI

/// 再生の操作。ウインドウの下に、いつも出しておく。
struct PlayerBar: View {
    @Bindable var player: Player
    /// 再生か一時停止。まだ何も流していないときは、流す曲を選ぶところから始める。
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 16) {
                buttons
                ArtworkView(data: player.info?.artwork)
                    .frame(width: 40, height: 40)
                VStack(spacing: 2) {
                    title
                    PlaybackPosition(player: player)
                }
                .frame(maxWidth: .infinity)
                volume
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("前の曲", systemImage: "backward.fill", action: player.previous)
                .help("前の曲")
                .disabled(player.song == nil)
            Button(player.isPlaying ? "一時停止" : "再生", systemImage: player.isPlaying ? "pause.fill" : "play.fill", action: toggle)
                .font(.title)
                // 記号が変わっても、両側のボタンが動かないようにする
                .frame(width: 28)
                .help(player.isPlaying ? "一時停止" : "再生")
            Button("次の曲", systemImage: "forward.fill", action: player.next)
                .help("次の曲")
                .disabled(player.song == nil)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var title: some View {
        HStack(spacing: 6) {
            if let problem = player.problem {
                Text(problem)
            } else if let song = player.song {
                Text(player.info?.title(for: song) ?? song.name)
                if let artist = player.info?.tags.artist, !artist.isEmpty {
                    Text(artist)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("再生していません")
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private var volume: some View {
        HStack(spacing: 6) {
            Image(systemName: "speaker.fill")
            Slider(value: $player.volume, in: 0...1) { Text("音量") }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 80)
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .help("音量")
    }
}

/// 再生位置。1秒に何度も変わるので、ほかの部分まで描き直さないように分けておく。
private struct PlaybackPosition: View {
    let player: Player

    /// つまみを動かしている間の位置。
    @State private var draggedTime: Double?
    @State private var isDragging = false

    private var duration: Double { max(player.info?.duration ?? 0, 0) }
    private var time: Double { min(draggedTime ?? player.time, duration) }

    var body: some View {
        HStack(spacing: 8) {
            Text(text(time))
            Slider(value: Binding(get: { time }, set: move), in: 0...max(duration, 1)) {
                Text("再生位置")
            } onEditingChanged: { isDragging in
                self.isDragging = isDragging
                if !isDragging, let draggedTime { player.seek(to: draggedTime) }
                draggedTime = nil
            }
            .labelsHidden()
            .controlSize(.small)
            .disabled(duration == 0)
            Text(text(duration))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    private func move(to time: Double) {
        if isDragging {
            // 動かしている間は、音は飛ばさない
            draggedTime = time
        } else {
            player.seek(to: time)
        }
    }

    private func text(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }
}

/// メニューバーの「再生」。
struct PlaybackCommands: Commands {
    let player: Player

    var body: some Commands {
        CommandMenu("再生") {
            Button(player.isPlaying ? "一時停止" : "再生", action: player.toggle)
            Button("次の曲", action: player.next)
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("前の曲", action: player.previous)
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
        }
    }
}
