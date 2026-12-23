import SwiftUI

struct SettingsView: View {
    @Bindable var updater: AppUpdater

    var body: some View {
        Form {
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
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
