import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    let app: AppModel

    @State private var isChoosingFolder = false

    var body: some View {
        @Bindable var updater = app.updater
        Form {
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
    }
}
