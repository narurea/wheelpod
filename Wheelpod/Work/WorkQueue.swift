import Foundation
import Observation

/// 時間のかかる作業1つ。
@Observable
final class Work {
    let title: String
    var detail = "準備しています…"
    /// どこまで進んだか（0〜1）。分からなければ `nil`。
    var fraction: Double?

    init(title: String) {
        self.title = title
    }
}

/// 終わった作業の結果。
struct WorkReport: Identifiable {
    let id = UUID()
    private(set) var title: String
    var message: String?
    var problems: [FileProblem] = []
    var isWarning = false

    /// 続けて行ったことの結果を足す。うまくいかなかったことがあれば、その題名を残す。
    mutating func addTitle(_ other: String) {
        if isWarning {
            message = "\(other)。" + (message ?? "")
        } else {
            title = other
        }
    }
}

/// 時間のかかる作業を、頼まれた順に1つずつ行う。
@Observable
final class WorkQueue: Identifiable {
    /// いま行っている作業。
    private(set) var current: Work?
    private(set) var reports: [WorkReport] = []

    private var waiting: [(work: Work, run: (Work) async -> WorkReport?)] = []
    private var idleActions: [() -> Void] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    var isBusy: Bool { current != nil }
    var waitingCount: Int { waiting.count }
    /// 作業が終わったら、アプリを更新して再起動するか。
    var hasIdleActions: Bool { !idleActions.isEmpty }

    func add(_ title: String, run: @escaping (Work) async -> WorkReport?) {
        if !isBusy { reports = [] }
        waiting.append((Work(title: title), run))
        startNext()
    }

    private func startNext() {
        guard current == nil, !waiting.isEmpty else { return }
        let (work, run) = waiting.removeFirst()
        current = work
        // 作業中に Mac がスリープすると、書き込みが途中で止まる
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: work.title)
        task = Task {
            let report = await run(work)
            ProcessInfo.processInfo.endActivity(activity)
            current = nil
            if let report { show(report) }
            startNext()
            if !isBusy {
                let actions = idleActions
                idleActions = []
                for action in actions { action() }
            }
        }
    }

    func cancelCurrent() {
        task?.cancel()
    }

    /// 待っている作業もやめて、いまの作業の後片付けが終わるまで待つ。
    func cancelAll() async {
        waiting = []
        task?.cancel()
        await task?.value
    }

    func whenIdle(_ action: @escaping () -> Void) {
        idleActions.append(action)
    }

    func show(_ report: WorkReport) {
        // 注意が必要な結果は残し、うまくいった結果は次の結果で置き換える
        reports.removeAll { !$0.isWarning }
        reports.append(report)
    }

    func dismiss(_ report: WorkReport) {
        reports.removeAll { $0.id == report.id }
    }
}
