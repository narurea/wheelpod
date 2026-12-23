import SwiftUI

@main
struct WheelpodApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    private var app: AppModel { delegate.app }

    var body: some Scene {
        Window("Wheelpod", id: "main") {
            ContentView(app: app)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("アップデートを確認…") {
                    app.updater.check()
                }
                .disabled(!app.updater.canCheck)
            }
            FileCommands()
        }

        Settings {
            SettingsView(app: app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppModel()

    /// コピーや削除の途中で終了しようとしたら、確認する。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard app.work.isBusy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "まだ作業が終わっていません"
        alert.informativeText = "終了すると、残りは中止します。途中のファイルが壊れたまま残ることはありません。"
        alert.addButton(withTitle: "中止して終了")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            await app.work.cancelAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
