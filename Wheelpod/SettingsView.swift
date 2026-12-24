import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    let app: AppModel

    @State private var isChoosingFolder = false

    var body: some View {
        @Bindable var updater = app.updater
        @Bindable var autoOpen = app.autoOpen
        Form {
            Section("iPod") {
                Toggle(isOn: $autoOpen.isOn) {
                    Text("つないだら Wheelpod を開く")
                    Text("Rockbox の入った iPod をつないだときだけ、自動で開きます。")
                }
                if autoOpen.isBlocked {
                    LabeledContent {
                        Button("システム設定を開く") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Text("macOS の設定で止められています")
                        Text("「バックグラウンドでの実行を許可」の Wheelpod をオンにしてください。")
                    }
                } else if let problem = autoOpen.problem {
                    LabeledContent {
                        Button("やり直す", action: autoOpen.apply)
                    } label: {
                        Text("自動で開くように設定できませんでした")
                        Text(problem)
                    }
                }
            }

            Section("ライブラリ") {
                LabeledContent {
                    Button("変更…") { isChoosingFolder = true }
                } label: {
                    Text("Mac の保存先")
                    Text((app.library.folder.path as NSString).abbreviatingWithTildeInPath)
                    Text("変更しても、いまの中身は移動しません。")
                }
                .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                    if let folder = try? result.get() { app.library.changeFolder(to: folder) }
                }
            }

            Section("アップデート") {
                LabeledContent {
                    Button("アップデートを確認") {
                        updater.check()
                    }
                    .disabled(!updater.canCheck)
                } label: {
                    Text("Wheelpod")
                    Text("バージョン \(updater.currentVersion)")
                }

                Toggle(isOn: $updater.checksAutomatically) {
                    Text("自動で確認する")
                    Text("1日に1回、新しい版があるかを確認します。")
                }

                LabeledContent {
                    Button("更新", action: app.downloaderUpdater.update)
                        .disabled(app.downloaderUpdater.isBusy)
                } label: {
                    Text("yt-dlp")
                    Text(app.downloaderUpdater.message)
                    Text("リンクから曲を取り込む部品です。取り込めなくなったら、更新してください。")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        // システム設定で許可して戻ってきたときも、表示を直す
        .onAppear(perform: autoOpen.checkPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            autoOpen.checkPermission()
        }
    }
}
