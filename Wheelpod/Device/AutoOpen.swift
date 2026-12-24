import Foundation
import Observation
import ServiceManagement

/// iPod をつないだら Wheelpod を開く設定。
///
/// ディスクがつながるたびに `NewDiskCheck` を動かすように、macOS（launchd）に頼んでおく。
@Observable
final class AutoOpen {
    nonisolated static let appIdentifier = "io.github.narurea.wheelpod"
    private static let key = "opensWhenConnected"

    var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.key)
            apply()
        }
    }
    /// システム設定の「ログイン項目と機能拡張」でオフにされている。
    private(set) var isBlocked = false
    private(set) var problem: String?

    private let agent: LaunchAgent
    private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        agent: LaunchAgent = LaunchAgent(
            name: "\(appIdentifier).new-disk-check", program: Bundle.main.executablePath ?? ""
        ),
        defaults: UserDefaults = .standard
    ) {
        self.agent = agent
        self.defaults = defaults
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    /// 設定のとおりに、macOS に頼む。すでにそうなっていれば、何もしない。
    ///
    /// アプリの場所が変わると頼み直しになるので、起動するたびに呼ぶ。
    func apply() {
        // アプリを開く前からつながっていた iPod に、アプリを閉じたあとで反応しないようにする
        _ = NewDiskCheck.newDisks(in: NewDiskCheck.connectedDisks(), defaults: defaults)
        task = Task { [previous = task, isOn, agent] in
            // 続けて切り替えたときに、順番が入れ替わらないようにする
            await previous?.value
            do {
                if isOn { try await agent.install() } else { try await agent.remove() }
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            checkPermission()
        }
    }

    func checkPermission() {
        isBlocked = isOn && SMAppService.statusForLegacyPlist(at: agent.file) == .requiresApproval
    }

    func finish() async {
        await task?.value
    }
}

/// ディスクがつながるたびに、macOS に `program` を動かしてもらうためのファイル。
///
/// 新しい `SMAppService` は、自己署名のアプリでは、登録や更新のあとの起動を断られることがあるので使わない。
nonisolated struct LaunchAgent: Sendable {
    let name: String
    let program: String
    var folder = URL.libraryDirectory.appending(component: "LaunchAgents", directoryHint: .isDirectory)
    var launchctl = URL(filePath: "/bin/launchctl")

    var file: URL { folder.appending(component: "\(name).plist") }
    private var session: String { "gui/\(getuid())" }

    /// ファイルの中身。書き方は `man launchd.plist` を参照。
    struct Contents: Codable, Equatable {
        var Label: String
        var ProgramArguments: [String]
        var StartOnMount = true
        /// システム設定の「ログイン項目と機能拡張」で、どのアプリのものかがわかるようにする。
        var AssociatedBundleIdentifiers = AutoOpen.appIdentifier
    }

    var contents: Contents { Contents(Label: name, ProgramArguments: [program, NewDiskCheck.argument]) }

    /// いま置いてあるファイルの中身。
    var saved: Contents? {
        try? PropertyListDecoder().decode(Contents.self, from: Data(contentsOf: file))
    }

    @concurrent
    func install() async throws {
        guard saved != contents else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await unload()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        try encoder.encode(contents).write(to: file, options: .atomic)
        do {
            try await ToolRun.run(launchctl, ["bootstrap", session, file.path], in: folder)
        } catch {
            // 次に起動したときに、やり直せるようにする
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    @concurrent
    func remove() async throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        await unload()
        try FileManager.default.removeItem(at: file)
    }

    /// まだ頼んでいないと失敗するが、そのままでよい。
    private func unload() async {
        try? await ToolRun.run(launchctl, ["bootout", "\(session)/\(name)"], in: folder)
    }
}
