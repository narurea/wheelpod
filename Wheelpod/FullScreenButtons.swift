import AppKit

/// フルスクリーンでも、左上の赤・黄・緑のボタンを出しておく。
///
/// macOS は、マウスを画面の上端に動かすまで、元のボタンの絵を消している。透明度を戻しても出てこないので、
/// 同じ見た目のボタンを、同じ位置に重ねる。
final class FullScreenButtons: NSObject {
    private var buttons: [NSButton] = []

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(show(_:)), name: NSWindow.didEnterFullScreenNotification, object: nil)
        center.addObserver(self, selector: #selector(hide(_:)), name: NSWindow.willExitFullScreenNotification, object: nil)
    }

    @objc private func show(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        add(.closeButton, "閉じる", to: window, action: #selector(NSWindow.performClose(_:)))
        // フルスクリーンのウインドウは、しまえない。ほかのアプリと同じく、灰色にしておく
        add(.miniaturizeButton, "しまう", to: window, action: nil)
        add(.zoomButton, "フルスクリーンを終了", to: window, action: #selector(NSWindow.toggleFullScreen(_:)))
    }

    private func add(_ type: NSWindow.ButtonType, _ name: String, to window: NSWindow, action: Selector?) {
        guard let original = window.standardWindowButton(type), let titlebar = original.superview,
              let picture = NSWindow.standardWindowButton(type, for: window.styleMask.subtracting(.fullScreen))
        else { return }
        picture.isEnabled = action != nil
        picture.setAccessibilityElement(false)
        // 標準のボタンは、`action` を変えても、押したときの動きが変わらない
        let button = NSButton(title: "", target: window, action: action)
        button.isTransparent = true
        button.isEnabled = action != nil
        button.setAccessibilityLabel(name)
        for view in [picture, button] {
            view.frame = original.frame
            view.autoresizingMask = original.autoresizingMask
            titlebar.addSubview(view)
            buttons.append(view)
        }
    }

    @objc private func hide(_ notification: Notification) {
        for button in buttons { button.removeFromSuperview() }
        buttons = []
    }
}
