import Foundation
import SwiftUI

enum TriPickDefaults {
    static let defaultBaseURL = "http://192.168.1.100:8765"
}

enum TriPickSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case pektino
    case twiclip
    case gofile
    case linkex
    case cache

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pektino: return "Pektino"
        case .twiclip: return "推特"
        case .gofile: return "Gofile"
        case .linkex: return "Linkex"
        case .cache: return "NAS 缓存"
        }
    }

    var badgeColor: Color {
        switch self {
        case .pektino: return Color(red: 1.0, green: 0.60, blue: 0.36)
        case .twiclip: return Color(red: 1.0, green: 0.36, blue: 0.48)
        case .gofile: return Color(red: 0.23, green: 0.65, blue: 1.0)
        case .linkex: return Color(red: 0.61, green: 0.48, blue: 1.0)
        case .cache: return Color(red: 0.22, green: 0.85, blue: 0.54)
        }
    }
}

enum ExploreFeedTab: String, CaseIterable, Identifiable {
    case pektino
    case all
    case twiclip
    case gofile
    case linkex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pektino: return "Pektino"
        case .all: return "聚合"
        case .twiclip: return "推特榜"
        case .gofile: return "Gofile"
        case .linkex: return "Linkex"
        }
    }
}

enum TriPickFormatters {
    static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return TriPickDefaults.defaultBaseURL
        }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    static func formatCount(_ count: Int64?) -> String {
        guard let count else { return "—" }
        if count >= 100_000_000 {
            return String(format: "%.2f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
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

    static func relativeTimeString(from iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        guard let date = f1.date(from: iso) ?? f2.date(from: iso) else {
            return ""
        }
        return relativeTimeString(fromDate: date)
    }

    static func relativeTimeString(fromUnix unix: TimeInterval?) -> String {
        guard let unix, unix > 0 else { return "" }
        return relativeTimeString(fromDate: Date(timeIntervalSince1970: unix))
    }

    private static func relativeTimeString(fromDate date: Date) -> String {
        let diff = max(0, Date().timeIntervalSince(date))
        let mins = Int(diff / 60)
        if mins < 1 { return "刚刚" }
        if mins < 60 { return "\(mins) 分钟前" }
        let hours = mins / 60
        if hours < 24 { return "\(hours) 小时前" }
        let days = hours / 24
        if days < 30 { return "\(days) 天前" }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: date)
    }

    static func queryEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }
}

struct TriPickItem: Codable, Identifiable, Equatable, Hashable, Sendable {
    let source: String
    let itemId: String
    let rank: Int?
    let ranks: [String: Int]?
    let title: String
    let account: String?
    let likes: Int64?
    let views: Int64?
    let downloads: Int64?
    let duration: Double?
    let fileCount: Int?
    let observedFiles: Int?
    let videos: Int?
    let bytes: Int64?
    let date: String?
    let cover: String?
    let thumbs: [String]?
    let videoURL: String?
    let mediaId: String?
    let page: String?
    let url: String?
    let tweet: String?
    let tags: [String]?
    let playable: Bool
    var cached: Bool
    var cacheKey: String?
    var savedAt: TimeInterval?
    var viewedAt: TimeInterval?

    var id: String { "\(source):\(itemId)" }

    var sourceEnum: TriPickSource {
        TriPickSource(rawValue: source) ?? .pektino
    }

    var isVideoPlayable: Bool {
        source == "pektino" || source == "twiclip" || source == "cache" || playable
    }

    var displayTitle: String {
        if source == "pektino" {
            return title.isEmpty ? "@\(itemId)" : title
        }
        if source == "twiclip" {
            return title.hasPrefix("推特") ? title : "推特视频 · \(title)"
        }
        return title.isEmpty ? itemId : title
    }

    var bestRankBadge: (text: String, rankValue: Int)? {
        if let rank, rank > 0 {
            return ("#\(rank)", rank)
        }
        guard let ranks, !ranks.isEmpty else { return nil }
        let ordered: [(key: String, label: String)] = [
            ("ranking_24h", "24h"),
            ("ranking_3d", "3天"),
            ("ranking_7d", "7天"),
        ]
        var best: (text: String, rankValue: Int)?
        for (k, lbl) in ordered {
            if let v = ranks[k], v > 0 {
                if best == nil || v < best!.rankValue {
                    best = ("\(lbl) #\(v)", v)
                }
            }
        }
        return best
    }

    enum CodingKeys: String, CodingKey {
        case source
        case itemId = "id"
        case rank, ranks, title, account, likes, views, downloads, duration
        case n, files, videos, bytes, date, cover, thumbs
        case videoURL = "video_url"
        case mediaId = "media_id"
        case page, url, tweet, tags, playable, cached, cacheKey, savedAt, viewedAt
    }

    init(
        source: String,
        itemId: String,
        rank: Int? = nil,
        ranks: [String: Int]? = nil,
        title: String,
        account: String? = nil,
        likes: Int64? = nil,
        views: Int64? = nil,
        downloads: Int64? = nil,
        duration: Double? = nil,
        fileCount: Int? = nil,
        observedFiles: Int? = nil,
        videos: Int? = nil,
        bytes: Int64? = nil,
        date: String? = nil,
        cover: String? = nil,
        thumbs: [String]? = nil,
        videoURL: String? = nil,
        mediaId: String? = nil,
        page: String? = nil,
        url: String? = nil,
        tweet: String? = nil,
        tags: [String]? = nil,
        playable: Bool = false,
        cached: Bool = false,
        cacheKey: String? = nil,
        savedAt: TimeInterval? = nil,
        viewedAt: TimeInterval? = nil
    ) {
        self.source = source
        self.itemId = itemId
        self.rank = rank
        self.ranks = ranks
        self.title = title
        self.account = account
        self.likes = likes
        self.views = views
        self.downloads = downloads
        self.duration = duration
        self.fileCount = fileCount
        self.observedFiles = observedFiles
        self.videos = videos
        self.bytes = bytes
        self.date = date
        self.cover = cover
        self.thumbs = thumbs
        self.videoURL = videoURL
        self.mediaId = mediaId
        self.page = page
        self.url = url
        self.tweet = tweet
        self.tags = tags
        self.playable = playable
        self.cached = cached
        self.cacheKey = cacheKey
        self.savedAt = savedAt
        self.viewedAt = viewedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? c.decode(String.self, forKey: .source)) ?? "pektino"
        itemId = (try? c.decode(String.self, forKey: .itemId)) ?? UUID().uuidString
        rank = try? c.decodeIfPresent(Int.self, forKey: .rank)
        ranks = try? c.decodeIfPresent([String: Int].self, forKey: .ranks)
        title = (try? c.decode(String.self, forKey: .title)) ?? itemId
        account = try? c.decodeIfPresent(String.self, forKey: .account)
        likes = try? c.decodeIfPresent(Int64.self, forKey: .likes)
        views = try? c.decodeIfPresent(Int64.self, forKey: .views)
        downloads = try? c.decodeIfPresent(Int64.self, forKey: .downloads)
        duration = try? c.decodeIfPresent(Double.self, forKey: .duration)
        fileCount = try? c.decodeIfPresent(Int.self, forKey: .n)
        observedFiles = try? c.decodeIfPresent(Int.self, forKey: .files)
        videos = try? c.decodeIfPresent(Int.self, forKey: .videos)
        bytes = try? c.decodeIfPresent(Int64.self, forKey: .bytes)
        date = try? c.decodeIfPresent(String.self, forKey: .date)
        cover = try? c.decodeIfPresent(String.self, forKey: .cover)
        thumbs = try? c.decodeIfPresent([String].self, forKey: .thumbs)
        videoURL = try? c.decodeIfPresent(String.self, forKey: .videoURL)
        mediaId = try? c.decodeIfPresent(String.self, forKey: .mediaId)
        page = try? c.decodeIfPresent(String.self, forKey: .page)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        tweet = try? c.decodeIfPresent(String.self, forKey: .tweet)
        tags = try? c.decodeIfPresent([String].self, forKey: .tags)
        playable = (try? c.decodeIfPresent(Bool.self, forKey: .playable)) ?? false
        cached = (try? c.decodeIfPresent(Bool.self, forKey: .cached)) ?? false
        cacheKey = try? c.decodeIfPresent(String.self, forKey: .cacheKey)
        savedAt = try? c.decodeIfPresent(TimeInterval.self, forKey: .savedAt)
        viewedAt = try? c.decodeIfPresent(TimeInterval.self, forKey: .viewedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(source, forKey: .source)
        try c.encode(itemId, forKey: .itemId)
        try c.encodeIfPresent(rank, forKey: .rank)
        try c.encodeIfPresent(ranks, forKey: .ranks)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(account, forKey: .account)
        try c.encodeIfPresent(likes, forKey: .likes)
        try c.encodeIfPresent(views, forKey: .views)
        try c.encodeIfPresent(downloads, forKey: .downloads)
        try c.encodeIfPresent(duration, forKey: .duration)
        try c.encodeIfPresent(fileCount, forKey: .n)
        try c.encodeIfPresent(observedFiles, forKey: .files)
        try c.encodeIfPresent(videos, forKey: .videos)
        try c.encodeIfPresent(bytes, forKey: .bytes)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(cover, forKey: .cover)
        try c.encodeIfPresent(thumbs, forKey: .thumbs)
        try c.encodeIfPresent(videoURL, forKey: .videoURL)
        try c.encodeIfPresent(mediaId, forKey: .mediaId)
        try c.encodeIfPresent(page, forKey: .page)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encodeIfPresent(tweet, forKey: .tweet)
        try c.encodeIfPresent(tags, forKey: .tags)
        try c.encode(playable, forKey: .playable)
        try c.encode(cached, forKey: .cached)
        try c.encodeIfPresent(cacheKey, forKey: .cacheKey)
        try c.encodeIfPresent(savedAt, forKey: .savedAt)
        try c.encodeIfPresent(viewedAt, forKey: .viewedAt)
    }

    var preferredOriginURL: String? {
        for raw in [tweet, page, url] {
            let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    func coverURL(baseURL: String, highRes: Bool = false) -> URL? {
        guard let cover, !cover.isEmpty else { return nil }
        let base = TriPickFormatters.normalizeBaseURL(baseURL)
        if cover.lowercased().hasPrefix("http://") || cover.lowercased().hasPrefix("https://") {
            return URL(string: cover)
        }
        var path = cover.hasPrefix("/") ? cover : "/\(cover)"
        if highRes && path.hasPrefix("/api/img?") && !path.contains("hi=1") {
            path += "&hi=1"
        }
        return URL(string: "\(base)\(path)")
    }

    func streamURL(baseURL: String) -> URL? {
        let base = TriPickFormatters.normalizeBaseURL(baseURL)
        if source == "cache", let cacheKey {
            var comps = URLComponents(string: "\(base)/api/cache/file")
            comps?.queryItems = [URLQueryItem(name: "key", value: cacheKey)]
            return comps?.url
        }
        if source == "pektino" {
            guard let videoURL, !videoURL.isEmpty else { return nil }
            var comps = URLComponents(string: "\(base)/api/stream/pektino")
            comps?.queryItems = [
                URLQueryItem(name: "id", value: itemId),
                URLQueryItem(name: "u", value: videoURL),
            ]
            return comps?.url
        }
        if source == "twiclip" {
            var comps = URLComponents(string: "\(base)/api/stream/twiclip")
            comps?.queryItems = [URLQueryItem(name: "id", value: itemId)]
            return comps?.url
        }
        return nil
    }
}

struct TriPickHealthResponse: Codable, Equatable, Sendable {
    let ok: Bool
    let ts: Int64?
    let cacheDir: String?
    let proxy: Bool?
    let cached: Int?

    enum CodingKeys: String, CodingKey {
        case ok, ts, proxy, cached
        case cacheDir = "cache_dir"
    }
}

struct PektinoListResponse: Codable, Sendable {
    let source: String?
    let page: Int?
    let hasMore: Bool?
    let items: [TriPickItem]

    enum CodingKeys: String, CodingKey {
        case source, page, items
        case hasMore = "has_more"
    }
}

struct TwiclipListResponse: Codable, Sendable {
    let source: String?
    let total: Int?
    let items: [TriPickItem]
}

struct GofileListResponse: Codable, Sendable {
    let source: String?
    let total: Int?
    let items: [TriPickItem]
}

struct LinkexListResponse: Codable, Sendable {
    let source: String?
    let total: Int?
    let hasMore: Bool?
    let nextCursor: String?
    let items: [TriPickItem]

    enum CodingKeys: String, CodingKey {
        case source, total, items
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
    }
}

struct CacheStatusResponse: Codable, Equatable, Sendable {
    let state: String
    let key: String?
    let file: String?
    let size: Int64?
    let done: Int64?
    let total: Int64?
    let pct: Int?
    let error: String?
}

struct CachedVideoEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    let key: String
    let file: String?
    let size: Int64
    let title: String
    let source: String
    let addedAt: TimeInterval
    let exists: Bool
    let mediaId: String?
    let tweet: String?
    let page: String?
    let account: String?

    var id: String { key }

    init(
        key: String,
        file: String?,
        size: Int64,
        title: String,
        source: String,
        addedAt: TimeInterval,
        exists: Bool,
        mediaId: String? = nil,
        tweet: String? = nil,
        page: String? = nil,
        account: String? = nil
    ) {
        self.key = key
        self.file = file
        self.size = size
        self.title = title
        self.source = source
        self.addedAt = addedAt
        self.exists = exists
        self.mediaId = mediaId
        self.tweet = tweet
        self.page = page
        self.account = account
    }

    enum CodingKeys: String, CodingKey {
        case key, file, size, title, source, exists, tweet, page, account
        case addedAt = "added_at"
        case mediaId = "media_id"
    }

    var bestOriginURL: String? {
        for raw in [tweet, page] {
            let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    var hasTweetOrigin: Bool {
        let trimmed = (tweet ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
    }

    func toPlayableItem() -> TriPickItem {
        let fallbackTitle = (account.flatMap { $0.isEmpty ? nil : "@\($0)" }) ?? (file ?? key)
        return TriPickItem(
            source: "cache",
            itemId: key,
            title: title.isEmpty ? fallbackTitle : title,
            account: account,
            bytes: size,
            mediaId: mediaId,
            page: page,
            url: bestOriginURL,
            tweet: tweet,
            playable: true,
            cached: true,
            cacheKey: key
        )
    }
}

struct CacheListResponse: Codable, Sendable {
    let dir: String
    let items: [CachedVideoEntry]
}

struct DetailFileEntry: Codable, Identifiable, Equatable, Sendable {
    let name: String?
    let kind: String?
    let fileKind: String?
    let bytes: Int64?
    let thumbnail: String?
    let url: String?
    let openURL: String?
    let available: Bool?

    var id: String { "\(name ?? "")-\(url ?? openURL ?? UUID().uuidString)" }

    var isVideo: Bool {
        kind == "video" || fileKind == "video"
    }

    var displayName: String {
        name ?? "未命名文件"
    }

    var resolvedLink: String? {
        url ?? openURL
    }

    enum CodingKeys: String, CodingKey {
        case name, kind, bytes, thumbnail, url, available
        case fileKind = "file_kind"
        case openURL = "open_url"
    }
}

struct GofileDetailResponse: Codable, Sendable {
    let post: String?
    let checked: String?
    let files: [DetailFileEntry]?
}

struct LinkexDetailInfo: Codable, Sendable {
    let title: String?
    let tags: [String]?
    let primarySource: LinkexPrimarySource?

    enum CodingKeys: String, CodingKey {
        case title, tags
        case primarySource = "primary_source"
    }
}

struct LinkexPrimarySource: Codable, Sendable {
    let detailURL: String?

    enum CodingKeys: String, CodingKey {
        case detailURL = "detail_url"
    }
}

struct LinkexDetailResponse: Codable, Sendable {
    let item: LinkexDetailInfo?
    let files: [DetailFileEntry]?
}

enum TriPickAspectMode: String, CaseIterable, Identifiable {
    case fit
    case fill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: return "完整画面"
        case .fill: return "沉浸铺满"
        }
    }
}

enum CacheTaskState: Equatable {
    case idle
    case downloading(Int)
    case cached
}
