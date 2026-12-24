import Foundation

nonisolated extension URLSession {
    /// 内容を取得する。続けて頼みすぎて断られたら（429）、少し待ってからやり直す。
    /// - Returns: 最後まで断られたときも、その応答を返す。
    @concurrent
    func patientData(for request: URLRequest) async throws -> (data: Data, status: Int, url: URL?) {
        var request = request
        request.setValue("Wheelpod", forHTTPHeaderField: "User-Agent")
        var (data, response) = try await data(for: request)
        for _ in 0..<2 {
            guard let refusal = response as? HTTPURLResponse, refusal.statusCode == 429 else { break }
            let delay = refusal.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
            try await Task.sleep(for: .seconds(min(max(delay, 1), 10)))
            (data, response) = try await self.data(for: request)
        }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0, response.url)
    }
}
