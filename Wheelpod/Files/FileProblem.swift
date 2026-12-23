import Foundation
import System

/// 操作できなかったファイルと、その理由。
nonisolated struct FileProblem: Error, Hashable, Sendable {
    let name: String
    let reason: String

    init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }

    init(name: String, error: any Error) {
        self.init(name: name, reason: explanation(of: error))
    }
}

nonisolated func explanation(of error: any Error) -> String {
    switch error {
    case let problem as FileProblem: problem.reason
    case let errno as Errno: errno.explanation
    default: error.localizedDescription
    }
}

nonisolated extension Errno {
    var explanation: String {
        switch self {
        case .noSuchFileOrDirectory: "見つかりません。"
        case .fileExists: "同じ名前のものがあります。"
        case .permissionDenied, .notPermitted: "アクセスが許可されていません。"
        case .fileNameTooLong: "名前が長すぎます。"
        case .noSpace: "空き容量がありません。"
        case .readOnlyFileSystem: "読み取り専用になっています。"
        case .ioError, .noSuchAddressOrDevice, .operationNotSupportedByDevice: "読み書きに失敗しました。"
        default: description
        }
    }
}
