import SwiftUI

/// Spotify のリンクから加えた曲について、音を取る動画を選ぶところ。
struct VideoPicker: View {
    let item: DownloadItem
    let downloads: DownloadList

    @State private var linkText = ""

    private var youtubePage: URL {
        URL(string: "https://www.youtube.com/results")!
            .appending(queryItems: [URLQueryItem(name: "search_query", value: VideoSearch.words(for: item.tags))])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("音を取る動画")
                .font(.headline)
            Text("音は Spotify のものではなく、YouTube のものです。")
                .font(.callout)
                .foregroundStyle(.secondary)
            switch item.state {
            case .searching:
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("探しています…")
                        .foregroundStyle(.secondary)
                }
            case .undecided:
                Label(
                    item.candidates.isEmpty ? "見つかりませんでした。YouTube のリンクを貼り付けてください。" : "合うものを選んでください。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            default:
                EmptyView()
            }
            ForEach(item.candidates, id: \.id) { video in
                CandidateRow(video: video, isChosen: video.id == item.video?.id, duration: item.duration) {
                    downloads.choose(video, for: item)
                }
            }
            .disabled(!item.canChooseVideo)
            if item.canEdit {
                HStack {
                    TextField("YouTube のリンク", text: $linkText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(useLink)
                    Button("使う") { useLink() }
                        .disabled(DownloadList.links(in: linkText).isEmpty)
                }
                .disabled(!item.canChooseVideo)
                Link("ブラウザで YouTube を開いて探す", destination: youtubePage)
                    .font(.callout)
                Button("いまの曲名で探し直す") { downloads.searchAgain(for: item) }
                    .disabled(!item.canChooseVideo)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func useLink() {
        guard let link = DownloadList.links(in: linkText).first else { return }
        downloads.choose(link, for: item)
        linkText = ""
    }
}

private struct CandidateRow: View {
    let video: VideoInfo
    let isChosen: Bool
    /// Spotify の曲の長さ（秒）。
    let duration: Double?
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                choose()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isChosen ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title)
                            .lineLimit(3)
                        Text(video.channel)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let length = video.duration {
                            Text(Self.lengthNote(length, comparedTo: duration))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let link = video.link {
                Link(destination: link) { Image(systemName: "arrow.up.forward.square") }
                    .help("ブラウザで開いて確かめる")
            }
        }
    }

    /// 「3:45（5 秒長い）」
    static func lengthNote(_ length: Double, comparedTo original: Double?) -> String {
        let text = Duration.seconds(length).formatted(.time(pattern: .minuteSecond))
        guard let original else { return text }
        let difference = Int((length - original).rounded())
        // YouTube の長さは、1秒ほどずれて出る
        return abs(difference) <= 1 ? "\(text)（同じ長さ）" : "\(text)（\(abs(difference)) 秒\(difference > 0 ? "長い" : "短い")）"
    }
}
