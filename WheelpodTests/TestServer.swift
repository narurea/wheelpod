import Foundation
import Testing

/// `scripts/fetch-tools.sh` で用意したツールのフォルダ。環境変数 `WHEELPOD_TEST_TOOLS` で渡す。
nonisolated let testTools = ProcessInfo.processInfo.environment["WHEELPOD_TEST_TOOLS"]
    .map { URL(filePath: $0, directoryHint: .isDirectory) }

/// 手元だけで動くサーバー。同梱する Deno で、`folder` の中身を配る。
nonisolated final class TestServer: Sendable {
    let folder: URL
    let address: String
    private let process = Process()

    /// 名前が「endless」で始まるファイルは、いつまでも終わらない。
    private static let script = """
        const types = { m4a: "audio/mp4", mp3: "audio/mpeg", png: "image/png", wav: "audio/wav" };
        const options = { hostname: "127.0.0.1", port: 0, onListen: ({ port }) => console.log(port) };
        Deno.serve(options, async (request) => {
            const name = new URL(request.url).pathname.slice(1);
            const headers = { "content-type": types[name.split(".").pop()] ?? "text/plain" };
            if (name.startsWith("endless")) {
                return new Response(new ReadableStream({ start: (body) => body.enqueue(new Uint8Array(4096)) }), { headers });
            }
            try {
                return new Response(await Deno.readFile(name), { headers });
            } catch {
                return new Response("not found", { status: 404 });
            }
        });
        """

    init(folder: URL, deno: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = Pipe()
        process.executableURL = deno
        process.arguments = ["eval", Self.script]
        process.currentDirectoryURL = folder
        process.environment = ProcessInfo.processInfo.environment
            .merging(["DENO_DIR": folder.appending(component: ".deno").path]) { $1 }
        process.standardOutput = output
        try process.run()
        let port = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        address = "http://127.0.0.1:\(try #require(Int(port.trimmingCharacters(in: .whitespacesAndNewlines))))"
    }

    deinit {
        kill(process.processIdentifier, SIGKILL)
    }

    func add(_ data: Data, as name: String) throws {
        try data.write(to: folder.appending(component: name))
    }

    /// 2秒の音が入った WAV ファイル。
    static let tone: Data = {
        func bytes(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        let rate = 44_100
        let sound = (0..<(rate * 2)).reduce(into: Data()) { sound, index in
            sound += bytes(Int16(sin(Double(index) * 440 * 2 * .pi / Double(rate)) * 8_000))
        }
        // 無圧縮、1チャンネル、16 ビット
        let format = bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(rate)) + bytes(UInt32(rate * 2))
            + bytes(UInt16(2)) + bytes(UInt16(16))
        return Data("RIFF".utf8) + bytes(UInt32(36 + sound.count)) + Data("WAVEfmt ".utf8) + bytes(UInt32(format.count)) + format
            + Data("data".utf8) + bytes(UInt32(sound.count)) + sound
    }()

    /// 1×1 の PNG 画像。
    static let picture = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
    )!
}
