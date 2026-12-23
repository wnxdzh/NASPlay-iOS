import Foundation

struct GitHubReleaseInfo: Codable, Equatable, Sendable {
    struct Asset: Codable, Equatable, Sendable {
        let name: String
        let size: Int64
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let publishedAt: String?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, assets
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    var ipaAsset: Asset? {
        assets.first { $0.name.lowercased().hasSuffix(".ipa") }
    }
}

enum AppVersionComparator {
    static func normalizedComponents(_ version: String) -> [Int] {
        var s = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
        if let dash = s.firstIndex(of: "-") { s = String(s[..<dash]) }
        return s.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func isNewer(_ remoteTag: String, than currentVersion: String) -> Bool {
        let r = normalizedComponents(remoteTag)
        let c = normalizedComponents(currentVersion)
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }
}

enum GitHubUpdateError: LocalizedError {
    case invalidRepo
    case unauthorizedOrPrivate
    case noReleaseFound
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidRepo: return "仓库格式无效（应为 owner/repo）"
        case .unauthorizedOrPrivate: return "无法访问仓库（若为私有仓库，请填写只读 GitHub Token 或将仓库改为公开）"
        case .noReleaseFound: return "暂未找到已发布的 Release 版本"
        case .httpStatus(let code): return "GitHub 返回错误（HTTP \(code)）"
        }
    }
}

final class GitHubUpdateChecker: Sendable {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    static var currentBuildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    func fetchLatestRelease(repo: String, token: String? = nil) async throws -> GitHubReleaseInfo {
        let cleanRepo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanRepo.contains("/"),
              let url = URL(string: "https://api.github.com/repos/\(cleanRepo)/releases/latest") else {
            throw GitHubUpdateError.invalidRepo
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("FeiNiuPlay-iOS", forHTTPHeaderField: "User-Agent")
        let cleanToken = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanToken.isEmpty {
            req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200...299: break
            case 401, 403: throw GitHubUpdateError.unauthorizedOrPrivate
            case 404: throw GitHubUpdateError.noReleaseFound
            default: throw GitHubUpdateError.httpStatus(http.statusCode)
            }
        }
        return try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
    }

    static func trollStoreInstallURL(for ipaDownloadURL: String) -> URL? {
        guard let encoded = ipaDownloadURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "apple-magnifier://install?url=\(encoded)")
    }
}
