import Foundation
import System

/// コピーの進み具合。
nonisolated struct CopyProgress: Sendable {
    /// いまコピーしているファイル。
    var name = ""
    /// 何個目のファイルか。1から数える。
    var number = 0
    let fileCount: Int
    var copiedBytes: Int64 = 0
    /// 動画を iPod 用に変換している間の、どこまで進んだか（0〜1）。
    var conversion: Double?
    let totalBytes: Int64

    /// 全体のどこまで進んだか（0〜1）。分からなければ `nil`。
    var fraction: Double? {
        totalBytes > 0 ? min(1, Double(copiedBytes) / Double(totalBytes)) : nil
    }
}

nonisolated struct CopyResult: Sendable {
    enum Interruption: Equatable, Sendable {
        case cancelled
        case failed(String)
    }

    var copiedCount = 0
    /// コピーしたもののうち、動画の数。
    var copiedVideoCount = 0
    /// 同じファイルがすでにあった数。
    let unchangedCount: Int
    /// 中身の違うファイルを、置き換えずに残した数。
    let keptCount: Int
    var problems: [FileProblem]
    /// 最後まで進まずに止まった理由。
    var interruption: Interruption?
}

nonisolated extension CopyPlan {
    /// 調べたとおりにコピーする。
    ///
    /// 途中で止まっても壊れたファイルを残さないように、見えないフォルダに最後まで書き込んでから、本来の場所に移す。
    /// - Parameter ffmpeg: 動画の変換に使う。
    @concurrent
    func run(
        replacingConflicts: Bool, ffmpeg: URL, progress updates: AsyncStream<CopyProgress>.Continuation
    ) async -> CopyResult {
        defer { updates.finish() }
        let files = replacingConflicts ? newFiles + conflicts : newFiles
        var result = CopyResult(
            unchangedCount: unchangedCount, keptCount: replacingConflicts ? 0 : conflicts.count, problems: problems
        )
        guard !files.isEmpty || !folders.isEmpty else { return result }

        var progress = CopyProgress(fileCount: files.count, totalBytes: files.reduce(0) { $0 + $1.size })
        if let message = shortageMessage(for: files) {
            result.interruption = .failed(message)
            return result
        }

        var writer: CopyWriter
        do {
            writer = try CopyWriter(place: destination)
        } catch {
            result.interruption = .failed("コピー先に書き込めません。\(explanation(of: error))")
            return result
        }
        defer { writer.finish() }

        // 動画は、Mac で変換してからコピーする
        let conversionFolder = URL.temporaryDirectory.appending(component: "Wheelpod-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: conversionFolder) }

        for file in files {
            let copiedBefore = progress.copiedBytes
            progress.name = file.item.name
            progress.number += 1
            updates.yield(progress)
            do {
                var item = file.item
                // 変換とコピーで、だいたい半分ずつ進むことにする
                var copyShare = 1.0
                if let conversion = file.conversion {
                    copyShare = 0.5
                    progress.conversion = 0
                    updates.yield(progress)
                    defer { progress.conversion = nil }
                    try FileManager.default.createDirectory(at: conversionFolder, withIntermediateDirectories: true)
                    item = try await conversion.run(item, in: conversionFolder, with: ffmpeg) { [progress] fraction in
                        var progress = progress
                        progress.conversion = fraction
                        progress.copiedBytes += Int64(Double(file.size) * fraction / 2)
                        updates.yield(progress)
                    }
                    progress.copiedBytes += file.size / 2
                }
                let share = copyShare * Double(file.size) / Double(max(1, item.size))
                try writer.copy(item, to: file) { count in
                    progress.copiedBytes += Int64(Double(count) * share)
                    updates.yield(progress)
                }
                result.copiedCount += 1
                if VideoFile.isVideo(file.destination) { result.copiedVideoCount += 1 }
            } catch is CancellationError {
                result.interruption = .cancelled
                return result
            } catch {
                result.problems.append(FileProblem(name: file.item.name, reason: writer.explanation(of: error)))
                if let message = writer.reasonToStop(after: error) {
                    result.interruption = .failed(message)
                    return result
                }
            }
            progress.copiedBytes = copiedBefore + file.size
        }

        for (old, new) in outdatedLyrics where FileItem(url: new) != nil {
            do {
                try destination.remove(old)
            } catch {
                result.problems.append(FileProblem(name: FileItem.name(of: old), error: error))
            }
        }

        // ファイルの入っていないフォルダは、ここで作る
        for folder in folders {
            do {
                try writer.makeFolders(upTo: folder)
            } catch {
                result.problems.append(FileProblem(name: folder.lastPathComponent, reason: writer.explanation(of: error)))
            }
        }
        return result
    }

    private func shortageMessage(for files: [File]) -> String? {
        var root = destination.root
        root.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? root.resourceValues(forKeys: keys), let free = values.volumeAvailableCapacity else { return nil }
        // Mac のディスクでは、必要になると macOS が空ける分も使える
        let available = max(Int64(free), values.volumeAvailableCapacityForImportantUsage ?? 0)
        let needed = neededBytes(for: files)
        guard needed > available else { return nil }
        return "空き容量が足りません。コピーには \(needed.formatted(.byteCount(style: .file))) 必要ですが、"
            + "空きは \(available.formatted(.byteCount(style: .file))) です。"
    }

    /// `files` を順にコピーするのに必要な空き容量。
    func neededBytes(for files: [File]) -> Int64 {
        // FAT32 では、ファイルごとに最大 32 KB の端数が出る
        let margin: Int64 = 32_768
        var used: Int64 = 0
        var needed: Int64 = 0
        for file in files {
            used += file.size + margin
            needed = max(needed, used)
            // iPod で置き換えるファイルは、新しいファイルを書き終えると消えて、そのぶん空く
            if destination.kind == .device, let replacedSize = file.replacedSize {
                used -= replacedSize + margin
            }
        }
        return needed
    }
}

/// コピー先への書き込み。
nonisolated private struct CopyWriter {
    enum Failure: Error {
        case reading(Errno)
        case writing(Errno)
        case sourceChanged
    }

    private let place: Place
    /// 書き込んでいる途中のファイルを置くフォルダ。「.」で始まるので、Rockbox の画面には出ない。
    private let staging: URL
    private var knownFolders: Set<String>
    private var buffer = [UInt8](repeating: 0, count: 1 << 20)

    init(place: Place) throws {
        self.place = place
        staging = place.root.appending(component: ".wheelpod-tmp")
        knownFolders = [place.root.path]
        // 前のコピーの途中で iPod が抜かれると、残っていることがある
        try? FileManager.default.removeItem(at: staging)
        try place.makeFolder(at: staging)
    }

    func finish() {
        try? FileManager.default.removeItem(at: staging)
        place.flush()
    }

    /// - Parameter item: 書き込む中身。変換した動画なら、`file.item` とは違う。
    mutating func copy(_ item: FileItem, to file: CopyPlan.File, onWrite: (Int) -> Void) throws {
        try makeFolders(upTo: file.destination.deletingLastPathComponent())
        let staged = staging.appending(component: "file")

        let input = try Self.reading { try FileDescriptor.open(FilePath(item.url.path), .readOnly) }
        defer { try? input.close() }
        let output = try Self.writing {
            try FileDescriptor.open(
                FilePath(staged.path), .writeOnly, options: [.create, .truncate],
                permissions: [.ownerReadWrite, .groupRead, .otherRead]
            )
        }
        do {
            try copyContents(of: item, from: input, to: output, onWrite: onWrite)
        } catch {
            try? output.close()
            throw error
        }
        try Self.writing { try output.close() }
        if place.kind == .library, file.replacedSize != nil {
            // Mac にあるのは原本なので、置き換える前のファイルはゴミ箱に残す
            try FileManager.default.trashItem(at: file.destination, resultingItemURL: nil)
        }
        try Self.writing { try place.rename(staged, to: file.destination) }
    }

    private mutating func copyContents(
        of item: FileItem, from input: FileDescriptor, to output: FileDescriptor, onWrite: (Int) -> Void
    ) throws {
        var copied: Int64 = 0
        while true {
            try Task.checkCancellation()
            let count = try Self.reading { try buffer.withUnsafeMutableBytes { try input.read(into: $0) } }
            if count == 0 { break }
            _ = try Self.writing {
                try buffer.withUnsafeBytes { try output.writeAll(UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
            }
            copied += Int64(count)
            onWrite(count)
        }
        guard copied == item.size else { throw Failure.sourceChanged }

        // 次のコピーで、同じファイルかどうかを時刻で見分ける
        let seconds = item.modified.timeIntervalSince1970
        let time = timespec(tv_sec: Int(seconds.rounded(.down)), tv_nsec: Int((seconds - seconds.rounded(.down)) * 1e9))
        try Self.writing {
            guard futimens(output.rawValue, [time, time]) == 0, fsync(output.rawValue) == 0
            else { throw Errno(rawValue: errno) }
        }
    }

    mutating func makeFolders(upTo folder: URL) throws {
        guard !knownFolders.contains(folder.path), place.components(of: folder)?.isEmpty == false else { return }
        if FileItem(url: folder)?.isFolder != true {
            try makeFolders(upTo: folder.deletingLastPathComponent())
            try Self.writing { try place.makeFolder(at: folder) }
        }
        knownFolders.insert(folder.path)
    }

    private static func reading<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let errno as Errno { throw Failure.reading(errno) }
    }

    private static func writing<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let errno as Errno { throw Failure.writing(errno) }
    }

    func explanation(of error: any Error) -> String {
        switch error {
        case Failure.reading(let errno): "読み込めませんでした。\(errno.explanation)"
        case Failure.writing(let errno): "書き込めませんでした。\(errno.explanation)"
        case Failure.sourceChanged: "コピーの途中で、元のファイルが変わりました。"
        case let problem as FileProblem: problem.reason
        default: error.localizedDescription
        }
    }

    /// 続けても同じように失敗するときは、その理由を返す。
    func reasonToStop(after error: any Error) -> String? {
        guard FileItem(url: place.root) != nil else { return "コピー先につながらなくなりました。" }
        return switch error {
        case Failure.writing(.noSpace): "空き容量がなくなりました。"
        case Failure.writing(.readOnlyFileSystem): "コピー先が読み取り専用になっています。"
        case Failure.writing(.ioError), Failure.writing(.noSuchAddressOrDevice), Failure.writing(.operationNotSupportedByDevice):
            "コピー先に書き込めなくなりました。"
        default: nil
        }
    }
}
