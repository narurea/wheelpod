import SwiftUI

@main
struct WheelpodApp: App {
    @State private var updater = AppUpdater()

    var body: some Scene {
        Window("Wheelpod", id: "main") {
            ContentView()
        }
        .defaultSize(width: 1000, height: 640)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("アップデートを確認…") {
                    updater.check()
                }
                .disabled(!updater.canCheck)
            }
        }

        Settings {
            SettingsView(updater: updater)
        }
    }
}
