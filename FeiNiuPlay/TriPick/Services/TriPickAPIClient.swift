import Foundation

enum TriPickAPIError: LocalizedError {
    case invalidURL(String)
    case httpStatus(Int)
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "无效的服务端地址：\(s)"
        case .httpStatus(let code): return "服务端返回 HTTP \(code)"
        case .serverMessage(let msg): return msg
        }
    }
}

final class TriPickAPIClient: Sendable {
    let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 45
            cfg.urlCache = URLCache(memoryCapacity: 48 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
            self.session = URLSession(configuration: cfg)
        }
    }

    private func buildURL(baseURL: String, path: String, query: [String: String] = [:]) throws -> URL {
        let base = TriPickFormatters.normalizeBaseURL(baseURL)
        guard var comps = URLComponents(string: "\(base)\(path)") else {
            throw TriPickAPIError.invalidURL("\(base)\(path)")
        }
        if !query.isEmpty {
            comps.queryItems = query.compactMap { k, v in
                v.isEmpty ? nil : URLQueryItem(name: k, value: v)
            }
        }
        guard let url = comps.url else {
            throw TriPickAPIError.invalidURL("\(base)\(path)")
        }
        return url
    }

    private func get<T: Decodable>(_ baseURL: String, path: String, query: [String: String] = [:]) async throws -> T {
        let url = try buildURL(baseURL: baseURL, path: path, query: query)
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TriPickAPIError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func fetchHealth(baseURL: String) async throws -> (health: TriPickHealthResponse, latencyMs: Int) {
        let start = ContinuousClock.now
        let health: TriPickHealthResponse = try await get(baseURL, path: "/api/health")
        let elapsed = start.duration(to: ContinuousClock.now)
        let ms = max(1, Int(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15))
        return (health, ms)
    }

    func fetchPektino(baseURL: String, tab: String, sort: String, page: Int, query: String) async throws -> PektinoListResponse {
        try await get(baseURL, path: "/api/pektino", query: [
            "tab": tab,
            "sort": sort,
            "page": String(page),
            "q": query,
        ])
    }

    func fetchTwiclip(baseURL: String, board: String, sort: String, offset: Int, query: String) async throws -> TwiclipListResponse {
        let effectiveSort = (board == "heat" || board == "newest") ? "rank" : sort
        return try await get(baseURL, path: "/api/twiclip", query: [
            "board": board,
            "sort": effectiveSort,
            "offset": String(offset),
            "q": query,
            "likes": "0",
        ])
    }

    func fetchGofile(baseURL: String, tab: String, offset: Int, limit: Int = 30, query: String) async throws -> GofileListResponse {
        try await get(baseURL, path: "/api/gofile", query: [
            "tab": tab,
            "offset": String(offset),
            "limit": String(limit),
            "q": query,
        ])
    }

    func fetchLinkex(baseURL: String, sort: String, cursor: String?, query: String) async throws -> LinkexListResponse {
        try await get(baseURL, path: "/api/linkex", query: [
            "sort": sort,
            "cursor": cursor ?? "",
            "q": query,
        ])
    }

    func fetchGofileDetail(baseURL: String, id: String) async throws -> GofileDetailResponse {
        try await get(baseURL, path: "/api/gofile/item", query: ["id": id])
    }

    func fetchLinkexDetail(baseURL: String, id: String) async throws -> LinkexDetailResponse {
        try await get(baseURL, path: "/api/linkex/item", query: ["id": id])
    }

    func fetchCacheList(baseURL: String) async throws -> CacheListResponse {
        try await get(baseURL, path: "/api/cache/list")
    }

    func addCache(baseURL: String, item: TriPickItem) async throws -> CacheStatusResponse {
        let url = try buildURL(baseURL: baseURL, path: "/api/cache/add")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: String] = [
            "source": item.source,
            "id": item.itemId,
            "u": item.videoURL ?? "",
            "title": item.displayTitle,
            "tweet": item.tweet ?? "",
            "page": item.page ?? "",
            "account": item.account ?? "",
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let err = try? JSONDecoder().decode(CacheStatusResponse.self, from: data), let msg = err.error {
                throw TriPickAPIError.serverMessage(msg)
            }
            throw TriPickAPIError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(CacheStatusResponse.self, from: data)
    }

    func fetchCacheStatus(baseURL: String, item: TriPickItem) async throws -> CacheStatusResponse {
        try await get(baseURL, path: "/api/cache/status", query: [
            "source": item.source,
            "id": item.itemId,
            "u": item.videoURL ?? "",
        ])
    }
}
