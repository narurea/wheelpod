import SwiftUI

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains(NewDiskCheck.argument) {
            NewDiskCheck.run()
        } else {
            WheelpodApp.main()
        }
    }
}

struct WheelpodApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    private var app: AppModel { delegate.app }

    var body: some Scene {
        Window("Wheelpod", id: "main") {
            ContentView(app: app)
                // `Window` の緑のボタンは、そのままだと、フルスクリーンではなく拡大になる
                .windowFullScreenBehavior(.enabled)
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("Wheelpod について", action: showAboutPanel)
                Button("アップデートを確認…") {
                    app.updater.check()
                }
                .disabled(!app.updater.canCheck)
            }
            FileCommands()
            PlaybackCommands(player: app.player)
        }

        Settings {
            SettingsView(app: app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppModel()
    private var nowPlaying: NowPlaying?
    private let fullScreenButtons = FullScreenButtons()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Toolbox.removeUnusedUpdates()
        nowPlaying = NowPlaying(player: app.player)
        app.autoOpen.apply()
    }

    /// コピーやダウンロードの途中で終了しようとしたら、確認する。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard app.queues.contains(where: \.isBusy) else {
            let playlists = app.devices.devices.map(\.playlists).filter(\.isBusy)
            guard !playlists.isEmpty else { return .terminateNow }
            // プレイリストの書き込みは、すぐに終わる
            Task {
                for playlists in playlists { await playlists.finish() }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        let alert = NSAlert()
        alert.messageText = "まだ作業が終わっていません"
        alert.informativeText = "終了すると、残りは中止します。途中のファイルが壊れたまま残ることはありません。"
        alert.addButton(withTitle: "中止して終了")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            for queue in app.queues { await queue.cancelAll() }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
