import Foundation

enum NASDefaults {
    static let defaultBaseURL = "http://192.168.1.100:13000"
}

enum NASFormatters {
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return NASDefaults.defaultBaseURL
        }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    static func encodePathSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved) ?? segment
    }

    static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func formatWatchTime(_ seconds: Int) -> String {
        if seconds <= 0 { return "0 分钟" }
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分钟" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        return m > 0 ? "\(h) 小时 \(m) 分钟" : "\(h) 小时"
    }

    static func formatBytes(_ bytes: Int64?) -> String {
        guard let bytes, bytes > 0 else { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

struct VideoItem: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    let title: String
    let path: String?
    let cover: String?
    let duration: Int?
    let size: Int64?
    let codec: String?
    let resolution: String?
    let hlsReady: Bool
    let createdAt: String?

    init(
        id: Int,
        title: String,
        path: String? = nil,
        cover: String? = nil,
        duration: Int? = nil,
        size: Int64? = nil,
        codec: String? = nil,
        resolution: String? = nil,
        hlsReady: Bool = false,
        createdAt: String? = nil
    ) {
        self.id = id
        self.title = title
        self.path = path
        self.cover = cover
        self.duration = duration
        self.size = size
        self.codec = codec
        self.resolution = resolution
        self.hlsReady = hlsReady
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, path, cover, duration, size, codec, resolution, hlsReady, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? "未命名视频 #\(id)"
        path = try c.decodeIfPresent(String.self, forKey: .path)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        size = try c.decodeIfPresent(Int64.self, forKey: .size)
        codec = try c.decodeIfPresent(String.self, forKey: .codec)
        resolution = try c.decodeIfPresent(String.self, forKey: .resolution)
        hlsReady = (try? c.decodeIfPresent(Bool.self, forKey: .hlsReady)) ?? false
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
    }

    var folderName: String {
        guard let path, !path.isEmpty else { return "默认目录" }
        let prefix = "/videos/"
        let relative = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
        let parts = relative.split(separator: "/").map(String.init)
        if parts.count >= 2 {
            return parts[0]
        }
        return "根目录"
    }

    var parsedDimensions: (width: Double, height: Double)? {
        guard let resolution, !resolution.isEmpty else { return nil }
        let normalized = resolution.lowercased().replacingOccurrences(of: "×", with: "x")
        let parts = normalized.split(separator: "x")
        guard parts.count == 2,
              let w = Double(parts[0]),
              let h = Double(parts[1]),
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }

    var isPortraitVideo: Bool {
        guard let dims = parsedDimensions else { return true }
        return dims.height >= dims.width
    }

    var formattedDuration: String {
        NASFormatters.formatDuration(duration.map(Double.init))
    }

    var formattedSize: String {
        NASFormatters.formatBytes(size)
    }

    func streamURL(baseURL: String) -> URL? {
        let base = NASFormatters.normalizeBaseURL(baseURL)
        if hlsReady {
            return URL(string: "\(base)/hls/\(id)/index.m3u8")
        }
        if let path, path.hasPrefix("/videos/") {
            let relative = String(path.dropFirst("/videos/".count))
            let encoded = relative
                .split(separator: "/", omittingEmptySubsequences: false)
                .map { NASFormatters.encodePathSegment(String($0)) }
                .joined(separator: "/")
            return URL(string: "\(base)/direct-videos/\(encoded)")
        }
        return URL(string: "\(base)/api/video/\(id)")
    }

    func coverURL(baseURL: String) -> URL? {
        let base = NASFormatters.normalizeBaseURL(baseURL)
        if let cover, !cover.isEmpty {
            if cover.lowercased().hasPrefix("http://") || cover.lowercased().hasPrefix("https://") {
                return URL(string: cover)
            }
            let normalizedCover = cover.hasPrefix("/") ? cover : "/\(cover)"
            return URL(string: "\(base)\(normalizedCover)")
        }
        return URL(string: "\(base)/api/covers/\(id).jpg")
    }
}

struct PlayHistoryItem: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let videoId: Int
    let progress: Int
    let updatedAt: String?
}

struct FavoriteToggleResponse: Codable, Equatable, Sendable {
    let favorited: Bool
    let videoId: Int?
}

struct DeleteVideoResponse: Codable, Equatable, Sendable {
    let success: Bool
}

struct DayStat: Codable, Equatable, Identifiable, Sendable {
    let date: String
    let seconds: Int
    let count: Int

    var id: String {
        date.isEmpty ? "all-\(seconds)-\(count)" : date
    }
}

struct WatchSummary: Codable, Equatable, Sendable {
    let totalSeconds: Int
    let totalCount: Int
    let byDay: [DayStat]
}

struct SmbSettings: Codable, Equatable, Sendable {
    var enabled: Bool
    var host: String
    var share: String
    var path: String
    var domain: String
    var username: String
    var password: String
    var videoDir: String

    static let empty = SmbSettings(
        enabled: false,
        host: "",
        share: "videos",
        path: "",
        domain: "",
        username: "",
        password: "",
        videoDir: "/videos"
    )
}

struct DedupItem: Codable, Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let path: String
    let fileName: String
    let size: Int64?
    let duration: Int?
    let createdAt: String?
    let favorited: Bool
    let fileMissing: Bool
}

struct DedupGroup: Codable, Identifiable, Equatable, Sendable {
    let key: String
    let label: String
    let keep: DedupItem
    let remove: [DedupItem]
    let reclaimBytes: Int64
    let verified: Bool

    var id: String { key }
}

struct DedupPreview: Codable, Equatable, Sendable {
    let totalVideos: Int
    let groupCount: Int
    let removableCount: Int
    let reclaimableBytes: Int64
    let groups: [DedupGroup]
    let trashPath: String
    let trashFileCount: Int
    let trashBytes: Int64
    let smbMode: Bool
}

struct DedupApplyResult: Codable, Equatable, Sendable {
    let removed: Int
    let reclaimedBytes: Int64
    let skipped: Int
    let trashPath: String
}

struct TrashInfo: Codable, Equatable, Sendable {
    let fileCount: Int
    let bytes: Int64
    let path: String
}

enum VideoAspectMode: String, CaseIterable, Identifiable {
    case smart = "smart"
    case fill = "fill"
    case fit = "fit"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: return "智能自适应"
        case .fill: return "沉浸铺满"
        case .fit: return "完整画面"
        }
    }

    var iconName: String {
        switch self {
        case .smart: return "sparkles.tv"
        case .fill: return "arrow.up.left.and.arrow.down.right"
        case .fit: return "aspectratio"
        }
    }

    func shouldFill(for video: VideoItem) -> Bool {
        switch self {
        case .smart: return video.isPortraitVideo
        case .fill: return true
        case .fit: return false
        }
    }
}

enum FeedSortMode: String, CaseIterable, Identifiable {
    case shuffle = "shuffle"
    case latest = "latest"
    case favorites = "favorites"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shuffle: return "推荐"
        case .latest: return "最新"
        case .favorites: return "收藏"
        }
    }
}
