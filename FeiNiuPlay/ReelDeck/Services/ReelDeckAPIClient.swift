import Foundation

struct ReelDeckAPIClient: Sendable {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: cfg)
    }

    func fetchLibrary(baseURL: String) async throws -> ReelDeckLibraryResponse {
        let url = try makeURL(baseURL: baseURL, path: "/api/library")
        let (data, resp) = try await session.data(from: url)
        try validate(resp)
        return try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(ReelDeckLibraryResponse.self, from: data)
        }.value
    }

    func rescanLibrary(baseURL: String) async throws {
        let url = try makeURL(baseURL: baseURL, path: "/api/library/rescan")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        let (_, resp) = try await session.data(for: req)
        try validate(resp)
    }

    func fetchFavorites(baseURL: String) async throws -> [String] {
        let url = try makeURL(baseURL: baseURL, path: "/api/favorites")
        let (data, resp) = try await session.data(from: url)
        try validate(resp)
        struct FavoritesDTO: Decodable { let favorites: [String]? }
        return try JSONDecoder().decode(FavoritesDTO.self, from: data).favorites ?? []
    }

    func toggleFavorite(baseURL: String, videoId: String) async throws -> Bool {
        let url = try makeURL(baseURL: baseURL, path: "/api/favorites/toggle")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["videoId": videoId])
        let (data, resp) = try await session.data(for: req)
        try validate(resp)
        struct ToggleDTO: Decodable {
            let favorited: Bool?
            let favorites: [String]?
        }
        let decoded = try JSONDecoder().decode(ToggleDTO.self, from: data)
        if let f = decoded.favorited { return f }
        return decoded.favorites?.contains(videoId) ?? false
    }

    func fetchProgress(baseURL: String) async throws -> [String: ReelDeckProgressItem] {
        let url = try makeURL(baseURL: baseURL, path: "/api/progress")
        let (data, resp) = try await session.data(from: url)
        try validate(resp)
        struct ProgressDTO: Decodable { let progress: [String: ReelDeckProgressItem]? }
        return try JSONDecoder().decode(ProgressDTO.self, from: data).progress ?? [:]
    }

    func saveProgress(baseURL: String, videoId: String, time: Double, duration: Double?) async {
        guard time.isFinite, time >= 0 else { return }
        guard let url = try? makeURL(baseURL: baseURL, path: "/api/progress") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Any] = ["videoId": videoId, "time": time]
        if let duration, duration.isFinite, duration > 0 {
            payload["duration"] = duration
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await session.data(for: req)
    }

    func deleteVideo(baseURL: String, videoId: String) async throws -> Bool {
        let encoded = videoId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? videoId
        let url = try makeURL(baseURL: baseURL, path: "/api/videos/\(encoded)")
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func batchDeleteVideos(baseURL: String, videoIds: [String]) async -> (deleted: [String], failed: [String]) {
        var deleted: [String] = []
        var failed: [String] = []
        await withTaskGroup(of: (String, Bool).self) { group in
            for id in videoIds {
                group.addTask {
                    let ok = (try? await deleteVideo(baseURL: baseURL, videoId: id)) ?? false
                    return (id, ok)
                }
            }
            for await (id, ok) in group {
                if ok { deleted.append(id) } else { failed.append(id) }
            }
        }
        return (deleted, failed)
    }

    private func makeURL(baseURL: String, path: String) throws -> URL {
        let normalized = ReelDeckFormatters.normalizeBaseURL(baseURL)
        guard let url = URL(string: normalized + path) else {
            throw URLError(.badURL)
        }
        return url
    }

    private func validate(_ resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
