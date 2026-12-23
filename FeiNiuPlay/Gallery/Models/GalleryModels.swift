import Foundation

enum GallerySourceKind: String, Codable, CaseIterable, Identifiable {
    case localGallery = "local-gallery"
    case komga = "komga"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .localGallery: return "本地画廊 (标准协议)"
        case .komga: return "Komga"
        }
    }
}

enum GalleryReadingMode: String, Codable, CaseIterable, Identifiable {
    case strip = "strip"
    case pagedLTR = "paged-ltr"
    case pagedRTL = "paged-rtl"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .strip: return "条漫"
        case .pagedLTR: return "左翻页"
        case .pagedRTL: return "右翻页"
        }
    }
}

struct GalleryPluginSource: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: GallerySourceKind
    var baseURL: String
    var username: String
    var password: String
    var apiKey: String
    var preferredMode: GalleryReadingMode
    var isBuiltIn: Bool

    var normalizedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static let defaults: [GalleryPluginSource] = [
        GalleryPluginSource(
            id: "feiniu-local-gallery",
            name: "NAS 1 · 本地画廊",
            kind: .localGallery,
            baseURL: "http://192.168.1.100:5010",
            username: "",
            password: "",
            apiKey: "",
            preferredMode: .strip,
            isBuiltIn: true
        ),
        GalleryPluginSource(
            id: "unraid-local-gallery",
            name: "NAS 2 · 本地画廊",
            kind: .localGallery,
            baseURL: "http://192.168.1.101:5010",
            username: "",
            password: "",
            apiKey: "",
            preferredMode: .strip,
            isBuiltIn: true
        ),
        GalleryPluginSource(
            id: "unraid-komga",
            name: "Komga · 漫画库",
            kind: .komga,
            baseURL: "http://192.168.1.101:25600",
            username: "",
            password: "",
            apiKey: "",
            preferredMode: .pagedRTL,
            isBuiltIn: true
        ),
    ]
}

struct GalleryAuthor: Identifiable, Hashable {
    let id: String
    let name: String
    var coverURL: URL?
    let latestDate: String?
    let volumeCount: Int
    var imageCount: Int
}

struct GalleryVolume: Identifiable, Hashable {
    let id: String
    let name: String
    let coverURL: URL?
    let imageCount: Int
    let latestDate: String?
    let earliestDate: String?
}

struct GalleryImage: Identifiable, Hashable {
    let id: String
    let name: String
    let dateLabel: String?
    let thumbURL: URL?
    let imageURL: URL
    let isGif: Bool
}

struct GalleryReaderPayload {
    let author: GalleryAuthor
    let volume: GalleryVolume
    let prevVolume: GalleryVolume?
    let nextVolume: GalleryVolume?
    let allVolumes: [GalleryVolume]
    var images: [GalleryImage]
}

struct GalleryReadingProgress: Codable, Identifiable, Equatable {
    var id: String { "\(sourceId)::\(authorId)" }
    let sourceId: String
    let sourceName: String
    let authorId: String
    let authorName: String
    let volumeId: String
    let volumeName: String
    let imageIndex: Int
    let updatedAt: TimeInterval
}
