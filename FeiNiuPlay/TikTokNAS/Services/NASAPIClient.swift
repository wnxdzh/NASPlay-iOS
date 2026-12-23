import Foundation

enum NASAPIError: LocalizedError {
    case invalidURL(String)
    case httpStatus(Int)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "无效的服务器地址：\(raw)"
        case .httpStatus(let code):
            return "服务器返回错误状态码（HTTP \(code)）"
        case .emptyResponse:
            return "服务器未返回有效数据"
        }
    }
}

final class NASAPIClient: Sendable {
    let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 30
            config.urlCache = URLCache(
                memoryCapacity: 48 * 1024 * 1024,
                diskCapacity: 256 * 1024 * 1024
            )
            self.session = URLSession(configuration: config)
        }
    }

    private func makeURL(baseURL: String, path: String) throws -> URL {
        let cleanBase = NASFormatters.normalizeBaseURL(baseURL)
        let full = "\(cleanBase)\(path)"
        guard let url = URL(string: full) else {
            throw NASAPIError.invalidURL(full)
        }
        return url
    }

    private func request<T: Decodable>(
        baseURL: String,
        path: String,
        method: String = "GET",
        jsonBody: [String: Any]? = nil,
        encodableBody: (any Encodable)? = nil
    ) async throws -> T {
        let url = try makeURL(baseURL: baseURL, path: path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        } else if let encodableBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(encodableBody))
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NASAPIError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func requestVoid(
        baseURL: String,
        path: String,
        method: String = "POST",
        jsonBody: [String: Any]? = nil,
        encodableBody: (any Encodable)? = nil
    ) async throws {
        let url = try makeURL(baseURL: baseURL, path: path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        } else if let encodableBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(encodableBody))
        }
        let (_, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NASAPIError.httpStatus(http.statusCode)
        }
    }

    func pingServer(baseURL: String) async throws -> (videoCount: Int, latencyMs: Int) {
        let start = ContinuousClock.now
        let videos: [VideoItem] = try await fetchVideos(baseURL: baseURL)
        let elapsed = start.duration(to: ContinuousClock.now)
        let ms = Int(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15)
        return (videos.count, max(1, ms))
    }

    func fetchVideos(baseURL: String) async throws -> [VideoItem] {
        try await request(baseURL: baseURL, path: "/api/videos")
    }

    func fetchFavoriteIDs(baseURL: String) async -> [Int] {
        (try? await request(baseURL: baseURL, path: "/api/favorites/ids")) ?? []
    }

    func fetchFavoriteVideos(baseURL: String) async throws -> [VideoItem] {
        try await request(baseURL: baseURL, path: "/api/favorites")
    }

    func toggleFavorite(baseURL: String, videoId: Int) async throws -> Bool {
        let res: FavoriteToggleResponse = try await request(
            baseURL: baseURL,
            path: "/api/favorites/\(videoId)",
            method: "POST"
        )
        return res.favorited
    }

    func fetchHistory(baseURL: String) async throws -> [PlayHistoryItem] {
        try await request(baseURL: baseURL, path: "/api/history")
    }

    func saveProgress(baseURL: String, videoId: Int, progressSeconds: Double) async {
        let clamped = max(0, Int(progressSeconds.rounded(.down)))
        guard clamped > 0 else { return }
        try? await requestVoid(
            baseURL: baseURL,
            path: "/api/history/\(videoId)",
            method: "POST",
            jsonBody: ["progress": clamped]
        )
    }

    func deleteVideo(baseURL: String, videoId: Int) async throws -> Bool {
        let res: DeleteVideoResponse = try await request(
            baseURL: baseURL,
            path: "/api/video/\(videoId)",
            method: "DELETE"
        )
        return res.success
    }

    func triggerScan(baseURL: String) async throws {
        try await requestVoid(baseURL: baseURL, path: "/api/scan", method: "POST")
    }

    func fetchWatchSummary(baseURL: String) async throws -> WatchSummary {
        try await request(baseURL: baseURL, path: "/api/stats/watch-summary")
    }

    func fetchSmbSettings(baseURL: String) async throws -> SmbSettings {
        try await request(baseURL: baseURL, path: "/api/settings/smb")
    }

    func saveAndScanSmbSettings(baseURL: String, settings: SmbSettings) async throws {
        try await requestVoid(
            baseURL: baseURL,
            path: "/api/settings/smb/scan",
            method: "POST",
            encodableBody: settings
        )
    }

    func fetchDedupPreview(baseURL: String) async throws -> DedupPreview {
        try await request(baseURL: baseURL, path: "/api/dedup/preview")
    }

    func applyDedup(baseURL: String, ids: [Int]) async throws -> DedupApplyResult {
        try await request(
            baseURL: baseURL,
            path: "/api/dedup/apply",
            method: "POST",
            jsonBody: ["ids": ids]
        )
    }

    func emptyDedupTrash(baseURL: String) async throws -> TrashInfo {
        try await request(
            baseURL: baseURL,
            path: "/api/dedup/trash/empty",
            method: "POST"
        )
    }
}

private struct AnyEncodable: Encodable {
    private let encodeClosure: (Encoder) throws -> Void

    init(_ wrapped: any Encodable) {
        self.encodeClosure = { encoder in
            try wrapped.encode(to: encoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        try encodeClosure(encoder)
    }
}
