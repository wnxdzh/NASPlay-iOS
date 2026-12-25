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

    /// Hierarchical sort key so dated videos ALWAYS rank above undated ones (never mixing
    /// `YYYYMMDD` integers with billion-scale `mtimeMs` timestamps), parsing `YYYY.MM.DD`,
    /// `YY.MM(.DD)`, `YYYYMMDD`, and `YYYYMM` across title, filename, and parent `folderPath`.
    var extractedDateKey: Int64? {
        if let key = dateSortKey, key > 0 {
            return key
        }
        if let parsed = Self.parseDateKey(in: title) ?? Self.parseDateKey(in: filename ?? "") {
            return parsed
        }
        if let folderPath, !folderPath.isEmpty {
            let segments = folderPath.split(separator: "/").reversed().map(String.init)
            for seg in segments {
                if let parsed = Self.parseDateKey(in: seg) {
                    return parsed
                }
            }
        }
        return nil
    }

    var effectiveSortKey: Int64 {
        extractedDateKey ?? 0
    }

    static func isNewestFirst(_ a: ReelDeckVideo, _ b: ReelDeckVideo) -> Bool {
        let da = a.extractedDateKey
        let db = b.extractedDateKey
        switch (da, db) {
        case let (ka?, kb?):
            if ka != kb { return ka > kb }
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            break
        }
        let ma = a.mtimeMs ?? 0
        let mb = b.mtimeMs ?? 0
        if ma != mb { return ma > mb }
        return a.title.localizedStandardCompare(b.title) == .orderedDescending
    }

    private static let ymdRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:^|[^\d])(?:20(\d{2})|(\d{2}))[.\-_/](0?[1-9]|1[0-2])(?:[.\-_/](0?[1-9]|[12]\d|3[01]))?(?:[^\d]|$)"#
    )
    private static let compact8Regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:^|[^\d])(20\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?:[^\d]|$)"#
    )
    private static let compact6Regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:^|[^\d])(20\d{2})(0[1-9]|1[0-2])(?:[^\d]|$)"#
    )

    static func parseDateKey(in text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)

        if let m = ymdRegex?.firstMatch(in: trimmed, range: range) {
            let yearStr: String? = {
                if let r = Range(m.range(at: 1), in: trimmed) { return "20" + trimmed[r] }
                if let r = Range(m.range(at: 2), in: trimmed) { return "20" + trimmed[r] }
                return nil
            }()
            if let yStr = yearStr, let y = Int64(yStr),
               let mr = Range(m.range(at: 3), in: trimmed),
               let month = Int64(trimmed[mr]) {
                var day: Int64 = 0
                if let dr = Range(m.range(at: 4), in: trimmed), let d = Int64(trimmed[dr]) {
                    day = d
                }
                return y * 10000 + month * 100 + day
            }
        }

        if let m = compact8Regex?.firstMatch(in: trimmed, range: range),
           let yr = Range(m.range(at: 1), in: trimmed),
           let mr = Range(m.range(at: 2), in: trimmed),
           let dr = Range(m.range(at: 3), in: trimmed),
           let y = Int64(trimmed[yr]), let mo = Int64(trimmed[mr]), let d = Int64(trimmed[dr]) {
            return y * 10000 + mo * 100 + d
        }

        if let m = compact6Regex?.firstMatch(in: trimmed, range: range),
           let yr = Range(m.range(at: 1), in: trimmed),
           let mr = Range(m.range(at: 2), in: trimmed),
           let y = Int64(trimmed[yr]), let mo = Int64(trimmed[mr]) {
            return y * 10000 + mo * 100
        }

        // Handle pure 4-digit year folder names like "2026" or "2020"
        if trimmed.count == 4, let y = Int64(trimmed), (1990...2099).contains(y) {
            return y * 10000
        }
        return nil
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
