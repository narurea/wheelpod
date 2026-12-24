import SwiftUI

/// 作業の進み具合と結果。ウインドウの下に出す。
struct WorkStatusBar: View {
    let queues: [WorkQueue]

    var body: some View {
        if queues.contains(where: { $0.isBusy || !$0.reports.isEmpty }) {
            VStack(spacing: 0) {
                Divider()
                // たまったときに上の画面を隠さないように、高さを抑えて、スクロールできるようにする
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.bottom)
                    .frame(maxHeight: 200)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .background(.bar)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(queues) { queue in
                ForEach(queue.reports) { report in
                    ReportRow(report: report) { queue.dismiss(report) }
                }
            }
            ForEach(queues) { queue in
                if let current = queue.current {
                    ProgressRow(work: current, queue: queue)
                }
            }
        }
    }
}

private struct ProgressRow: View {
    let work: Work
    let queue: WorkQueue

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(work.title)
                    if queue.waitingCount > 0 {
                        Text("ほかに \(queue.waitingCount) 件待っています")
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: work.fraction)
                    .progressViewStyle(.linear)
                Text(work.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if queue.hasIdleActions {
                    Text("終わったら、Wheelpod を更新して再起動します。")
                        .font(.callout)
                }
            }
            Button("中止", systemImage: "xmark.circle.fill", action: queue.cancelCurrent)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("中止")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct ReportRow: View {
    let report: WorkReport
    let dismiss: () -> Void

    @State private var showsProblems = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: report.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(report.isWarning ? .yellow : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.title)
                if let message = report.message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !report.problems.isEmpty {
                Button("くわしく見る") { showsProblems = true }
                    .popover(isPresented: $showsProblems) { ProblemList(problems: report.problems) }
            }
            Button("閉じる", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("閉じる")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct ProblemList: View {
    let problems: [FileProblem]

    var body: some View {
        List(problems, id: \.self) { problem in
            VStack(alignment: .leading) {
                Text(problem.name)
                Text(problem.reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 420, height: 280)
    }
}
