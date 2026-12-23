import Foundation

enum ReelDeckDefaults {
    static let defaultBaseURL = "http://192.168.1.100:3000"
}

enum ReelDeckFormatters {
    static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return ReelDeckDefaults.defaultBaseURL
        }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    static func resolveURL(baseURL: String, path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://") {
            return URL(string: path)
        }
        let base = normalizeBaseURL(baseURL)
        let sep = path.hasPrefix("/") ? "" : "/"
        return URL(string: base + sep + path)
    }

    static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func formatBytes(_ bytes: Int64?) -> String {
        guard let bytes, bytes > 0 else { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }
}

struct ReelDeckLibraryResponse: Codable, Sendable {
    let mediaDirLabel: String?
    let isDemoLibrary: Bool?
    let scannedAt: Double?
    let libraries: [ReelDeckLibrary]?
    let authors: [ReelDeckAuthor]?
    let totalAuthors: Int?
    let totalVideos: Int?
}

struct ReelDeckLibrary: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let relativePath: String?
    let authorCount: Int?
    let videoCount: Int?
    let coverUrl: String?
    let authors: [ReelDeckAuthor]?
}

struct ReelDeckAuthor: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let libraryId: String?
    let libraryName: String?
    let coverUrl: String?
    let videoCount: Int?
    let latestDate: String?
    let flatVideos: [ReelDeckVideo]?
}

struct ReelDeckVideo: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let authorId: String?
    let authorName: String?
    let libraryId: String?
    let libraryName: String?
    let filename: String?
    let title: String
    let dateLabel: String?
    let dateSortKey: Int64?
    let folderPath: String?
    let streamUrl: String
    let posterUrl: String?
    let sizeBytes: Int64?
    let mtimeMs: Double?

    /// Ensures newest videos always sort first, including `YY.MM` / `YYYY.MM.DD` filename prefixes.
    var effectiveSortKey: Int64 {
        if let key = dateSortKey, key > 0 {
            return key
        }
        if let parsed = Self.parseLeadingDateKey(from: title) ?? Self.parseLeadingDateKey(from: filename ?? "") {
            return parsed
        }
        if let mtimeMs, mtimeMs > 0 {
            return Int64(mtimeMs / 1000.0)
        }
        return 0
    }

    private static let leadingDateRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^(?:20(\d{2})|(\d{2}))[.\-_](\d{1,2})(?:[.\-_](\d{1,2}))?"#
    )

    static func parseLeadingDateKey(from text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let regex = leadingDateRegex,
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) else {
            return nil
        }
        let yearStr: String? = {
            if let r = Range(match.range(at: 1), in: trimmed) { return "20" + trimmed[r] }
            if let r = Range(match.range(at: 2), in: trimmed) { return "20" + trimmed[r] }
            return nil
        }()
        guard let yStr = yearStr, let year = Int64(yStr),
              let mRange = Range(match.range(at: 3), in: trimmed),
              let month = Int64(trimmed[mRange]), (1...12).contains(month) else {
            return nil
        }
        var day: Int64 = 0
        if let dRange = Range(match.range(at: 4), in: trimmed),
           let d = Int64(trimmed[dRange]), (1...31).contains(d) {
            day = d
        }
        return year * 10000 + month * 100 + day
    }
}

struct ReelDeckProgressItem: Codable, Equatable, Sendable {
    let videoId: String
    let time: Double
    let duration: Double?
    let updatedAt: Double?
}

struct ReelDeckPlayerSession: Identifiable, Equatable {
    let id = UUID()
    let author: ReelDeckAuthor
    let videos: [ReelDeckVideo]
    let initialVideoID: String
    let initialSeekSeconds: Double
}
