import AppKit

/// 「Wheelpod について」の画面を出す。
func showAboutPanel() {
    let text = """
        曲の取り込みには、同梱した [yt-dlp](https://github.com/yt-dlp/yt-dlp)、[Deno](https://deno.com)、\
        [FFmpeg](https://ffmpeg.org)、[LAME](https://lame.sourceforge.io) を使っています。\
        [ライセンスと入手元](https://github.com/narurea/wheelpod#readme)
        """
    let markdown = (try? AttributedString(markdown: text)) ?? AttributedString(text)
    let credits = NSMutableAttributedString(attributedString: NSAttributedString(markdown))
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    credits.addAttributes(
        [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ],
        range: NSRange(location: 0, length: credits.length)
    )
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
}
