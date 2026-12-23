import AppKit

/// 確認の画面を出し、押されたボタンの番号（左右の並びに関係なく、`buttons` の順に 0 から）を返す。
///
/// 最後のボタンは、Esc キーでも押せる。
@discardableResult
func ask(_ title: String, _ message: String, buttons: [String], isDestructive: Bool = false) async -> Int {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    for button in buttons {
        alert.addButton(withTitle: button)
    }
    alert.buttons.first?.hasDestructiveAction = isDestructive
    if buttons.count > 1 {
        alert.buttons.last?.keyEquivalent = "\u{1b}"
    }
    // ほかのアプリを使っている間は、mainWindow が nil になる
    let window = NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    let response = if let window {
        await alert.beginSheetModal(for: window)
    } else {
        alert.runModal()
    }
    return response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}
