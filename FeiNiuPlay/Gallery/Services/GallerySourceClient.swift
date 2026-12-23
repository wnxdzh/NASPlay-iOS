import Foundation

enum GallerySourceError: LocalizedError {
    case invalidURL
    case unreachable(String)
    case unauthorized
    case serverError(Int, String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "服务器地址格式无效"
        case .unreachable(let msg): return "无法连接服务器（可能未开机或不在同一网络）：\(msg)"
        case .unauthorized: return "认证失败，请检查账号密码或 API Key"
        case .serverError(let code, let msg): return "服务器返回错误 (\(code))：\(msg)"
        case .unsupported(let msg): return msg
        }
    }
}

final class GallerySourceClient {
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 30
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    func authHeaders(for source: GalleryPluginSource) -> [String: String] {
        guard source.kind == .komga else { return [:] }
        if !source.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            return ["X-API-Key": source.apiKey.trimmingCharacters(in: .whitespaces)]
        }
        if !source.username.isEmpty {
            let raw = "\(source.username):\(source.password)"
            let b64 = Data(raw.utf8).base64EncodedString()
            return ["Authorization": "Basic \(b64)"]
        }
        return [:]
    }

    private func request(_ url: URL, source: GalleryPluginSource, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 8) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        for (k, v) in authHeaders(for: source) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw GallerySourceError.unreachable("无效响应")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw GallerySourceError.unauthorized
            }
            guard (200...299).contains(http.statusCode) else {
                let text = String(data: data, encoding: .utf8) ?? ""
                throw GallerySourceError.serverError(http.statusCode, text)
            }
            return data
        } catch let err as GallerySourceError {
            throw err
        } catch {
            throw GallerySourceError.unreachable(error.localizedDescription)
        }
    }

    func fetchAuthors(source: GalleryPluginSource) async throws -> [GalleryAuthor] {
        switch source.kind {
        case .localGallery:
            return try await fetchLocalGalleryAuthors(source: source)
        case .komga:
            return try await fetchKomgaSeries(source: source)
        }
    }

    func rescan(source: GalleryPluginSource) async throws -> String {
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        switch source.kind {
        case .localGallery:
            let data = try await request(base.appendingPathComponent("api/rescan"), source: source, method: "POST", timeout: 60)
            let res = try JSONDecoder().decode(LocalRescanDTO.self, from: data)
            return "扫描完成：\(res.authors) 位画师，\(res.images) 张图片 (\(res.durationMs)ms)"
        case .komga:
            let libsData = try await request(base.appendingPathComponent("api/v1/libraries"), source: source)
            let libs = try JSONDecoder().decode([KomgaLibDTO].self, from: libsData)
            for lib in libs {
                _ = try? await request(base.appendingPathComponent("api/v1/libraries/\(lib.id)/scan"), source: source, method: "POST")
            }
            return "已触发 Komga 扫描（\(libs.count) 个媒体库）"
        }
    }

    func fetchVolumes(source: GalleryPluginSource, author: GalleryAuthor) async throws -> [GalleryVolume] {
        switch source.kind {
        case .localGallery:
            return try await fetchLocalGalleryVolumes(source: source, authorId: author.id)
        case .komga:
            return try await fetchKomgaBooks(source: source, seriesId: author.id)
        }
    }

    func fetchReaderPayload(source: GalleryPluginSource, author: GalleryAuthor, volume: GalleryVolume, allVolumes: [GalleryVolume]) async throws -> GalleryReaderPayload {
        switch source.kind {
        case .localGallery:
            return try await fetchLocalGalleryReader(source: source, volumeId: volume.id)
        case .komga:
            return try await fetchKomgaPages(source: source, author: author, volume: volume, allVolumes: allVolumes)
        }
    }

    func setAuthorCover(source: GalleryPluginSource, authorId: String, imageId: String) async throws {
        guard source.kind == .localGallery else {
            throw GallerySourceError.unsupported("Komga 暂不支持从客户端修改封面")
        }
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let body = try JSONEncoder().encode(["imageId": imageId])
        _ = try await request(base.appendingPathComponent("api/authors/\(authorId)/cover"), source: source, method: "POST", body: body)
    }

    func deleteImage(source: GalleryPluginSource, imageId: String) async throws {
        guard source.kind == .localGallery else {
            throw GallerySourceError.unsupported("Komga 不支持删除单张图片")
        }
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        _ = try await request(base.appendingPathComponent("api/images/\(imageId)/delete"), source: source, method: "POST")
    }

    func deleteImages(source: GalleryPluginSource, imageIds: [String]) async throws -> Int {
        guard source.kind == .localGallery else {
            throw GallerySourceError.unsupported("Komga 不支持删除图片")
        }
        guard !imageIds.isEmpty else { return 0 }
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let body = try JSONEncoder().encode(["ids": imageIds])
        do {
            let data = try await request(base.appendingPathComponent("api/images/batch-delete"), source: source, method: "POST", body: body, timeout: 25)
            let res = try JSONDecoder().decode(BatchDelDTO.self, from: data)
            return res.count
        } catch GallerySourceError.serverError(404, _) {
            var count = 0
            for iid in imageIds {
                try await deleteImage(source: source, imageId: iid)
                count += 1
            }
            return count
        }
    }

    func syncProgress(source: GalleryPluginSource, authorId: String, volumeId: String, imageIndex: Int) async {
        guard source.kind == .localGallery,
              let base = URL(string: source.normalizedBaseURL) else { return }
        let body: [String: Any] = ["authorId": authorId, "volumeId": volumeId, "imageIndex": imageIndex]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        _ = try? await request(base.appendingPathComponent("api/progress"), source: source, method: "POST", body: data, timeout: 4)
    }

    private func fetchLocalGalleryAuthors(source: GalleryPluginSource) async throws -> [GalleryAuthor] {
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(base.appendingPathComponent("api/authors"), source: source)
        let res = try JSONDecoder().decode(LocalAuthorsDTO.self, from: data)
        return res.authors.map { a in
            GalleryAuthor(
                id: a.id,
                name: a.name,
                coverURL: a.coverId.map { base.appendingPathComponent("thumb/\($0)") },
                latestDate: a.latestDate,
                volumeCount: a.volumeCount,
                imageCount: a.imageCount
            )
        }
    }

    private func fetchLocalGalleryVolumes(source: GalleryPluginSource, authorId: String) async throws -> [GalleryVolume] {
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(base.appendingPathComponent("api/authors/\(authorId)"), source: source)
        let res = try JSONDecoder().decode(LocalAuthorDetailDTO.self, from: data)
        return res.volumes.map { v in
            GalleryVolume(
                id: v.id,
                name: v.name,
                coverURL: v.coverId.map { base.appendingPathComponent("thumb/\($0)") },
                imageCount: v.imageCount,
                latestDate: v.latestDate,
                earliestDate: v.earliestDate
            )
        }
    }

    private func fetchLocalGalleryReader(source: GalleryPluginSource, volumeId: String) async throws -> GalleryReaderPayload {
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(base.appendingPathComponent("api/volumes/\(volumeId)"), source: source)
        let res = try JSONDecoder().decode(LocalVolumeDetailDTO.self, from: data)

        func mapVol(_ v: LocalVolRefDTO?) -> GalleryVolume? {
            guard let v else { return nil }
            return GalleryVolume(id: v.id, name: v.name, coverURL: nil, imageCount: v.imageCount, latestDate: nil, earliestDate: nil)
        }

        let author = GalleryAuthor(id: res.author.id, name: res.author.name, coverURL: nil, latestDate: res.volume.latestDate, volumeCount: res.allVolumes.count, imageCount: res.volume.imageCount)
        let curVol = GalleryVolume(id: res.volume.id, name: res.volume.name, coverURL: nil, imageCount: res.volume.imageCount, latestDate: res.volume.latestDate, earliestDate: res.volume.earliestDate)
        let images = res.images.map { img in
            GalleryImage(
                id: img.id,
                name: img.name,
                dateLabel: img.dateLabel,
                thumbURL: base.appendingPathComponent("thumb/\(img.id)"),
                imageURL: base.appendingPathComponent("image/\(img.id)"),
                isGif: img.isGif
            )
        }

        return GalleryReaderPayload(
            author: author,
            volume: curVol,
            prevVolume: mapVol(res.prevVolume),
            nextVolume: mapVol(res.nextVolume),
            allVolumes: res.allVolumes.map { GalleryVolume(id: $0.id, name: $0.name, coverURL: nil, imageCount: $0.imageCount, latestDate: nil, earliestDate: nil) },
            images: images
        )
    }

    private func fetchKomgaSeries(source: GalleryPluginSource) async throws -> [GalleryAuthor] {
        guard var comps = URLComponents(string: "\(source.normalizedBaseURL)/api/v1/series") else {
            throw GallerySourceError.invalidURL
        }
        comps.queryItems = [URLQueryItem(name: "size", value: "200")]
        guard let url = comps.url, let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(url, source: source)
        let res = try JSONDecoder().decode(KomgaSeriesPageDTO.self, from: data)
        return res.content.map { s in
            GalleryAuthor(
                id: s.id,
                name: s.metadata?.title ?? s.name,
                coverURL: base.appendingPathComponent("api/v1/series/\(s.id)/thumbnail"),
                latestDate: nil,
                volumeCount: s.booksCount,
                imageCount: s.booksCount
            )
        }
    }

    private func fetchKomgaBooks(source: GalleryPluginSource, seriesId: String) async throws -> [GalleryVolume] {
        guard var comps = URLComponents(string: "\(source.normalizedBaseURL)/api/v1/series/\(seriesId)/books") else {
            throw GallerySourceError.invalidURL
        }
        comps.queryItems = [URLQueryItem(name: "size", value: "500")]
        guard let url = comps.url, let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(url, source: source)
        let res = try JSONDecoder().decode(KomgaBookPageDTO.self, from: data)
        return res.content.map { b in
            GalleryVolume(
                id: b.id,
                name: b.metadata?.title ?? b.name,
                coverURL: base.appendingPathComponent("api/v1/books/\(b.id)/thumbnail"),
                imageCount: b.media.pagesCount,
                latestDate: nil,
                earliestDate: nil
            )
        }
    }

    private func fetchKomgaPages(source: GalleryPluginSource, author: GalleryAuthor, volume: GalleryVolume, allVolumes: [GalleryVolume]) async throws -> GalleryReaderPayload {
        guard let base = URL(string: source.normalizedBaseURL) else { throw GallerySourceError.invalidURL }
        let data = try await request(base.appendingPathComponent("api/v1/books/\(volume.id)/pages"), source: source)
        let pages = try JSONDecoder().decode([KomgaPageDTO].self, from: data)
        let images = pages.map { p in
            GalleryImage(
                id: "\(volume.id)_\(p.number)",
                name: p.fileName ?? "Page \(p.number)",
                dateLabel: nil,
                thumbURL: nil,
                imageURL: base.appendingPathComponent("api/v1/books/\(volume.id)/pages/\(p.number)"),
                isGif: p.mediaType == "image/gif"
            )
        }
        let idx = allVolumes.firstIndex(where: { $0.id == volume.id })
        let prevV = idx.flatMap { $0 > 0 ? allVolumes[$0 - 1] : nil }
        let nextV = idx.flatMap { $0 + 1 < allVolumes.count ? allVolumes[$0 + 1] : nil }
        return GalleryReaderPayload(
            author: author,
            volume: volume,
            prevVolume: prevV,
            nextVolume: nextV,
            allVolumes: allVolumes,
            images: images
        )
    }
}

private struct LocalRescanDTO: Decodable { let authors: Int; let images: Int; let durationMs: Int }
private struct BatchDelDTO: Decodable { let count: Int }
private struct LocalAuthorsDTO: Decodable { let authors: [LocalAuthorItemDTO] }
private struct LocalAuthorItemDTO: Decodable { let id: String; let name: String; let coverId: String?; let latestDate: String?; let volumeCount: Int; let imageCount: Int }
private struct LocalAuthorDetailDTO: Decodable { let volumes: [LocalVolItemDTO] }
private struct LocalVolItemDTO: Decodable { let id: String; let name: String; let coverId: String?; let imageCount: Int; let latestDate: String?; let earliestDate: String? }
private struct LocalVolRefDTO: Decodable { let id: String; let name: String; let imageCount: Int }
private struct LocalVolumeDetailDTO: Decodable { let author: LocalSimpleAuthorDTO; let volume: LocalVolDetailInnerDTO; let prevVolume: LocalVolRefDTO?; let nextVolume: LocalVolRefDTO?; let allVolumes: [LocalVolRefDTO]; let images: [LocalImgItemDTO] }
private struct LocalSimpleAuthorDTO: Decodable { let id: String; let name: String }
private struct LocalVolDetailInnerDTO: Decodable { let id: String; let name: String; let imageCount: Int; let latestDate: String?; let earliestDate: String? }
private struct LocalImgItemDTO: Decodable { let id: String; let name: String; let dateLabel: String?; let isGif: Bool }
private struct KomgaLibDTO: Decodable { let id: String }
private struct KomgaSeriesPageDTO: Decodable { let content: [KomgaSeriesItemDTO] }
private struct KomgaSeriesItemDTO: Decodable { let id: String; let name: String; let booksCount: Int; let metadata: KomgaMetaDTO? }
private struct KomgaMetaDTO: Decodable { let title: String? }
private struct KomgaBookPageDTO: Decodable { let content: [KomgaBookItemDTO] }
private struct KomgaBookItemDTO: Decodable { let id: String; let name: String; let media: KomgaMediaDTO; let metadata: KomgaMetaDTO? }
private struct KomgaMediaDTO: Decodable { let pagesCount: Int }
private struct KomgaPageDTO: Decodable { let number: Int; let fileName: String?; let mediaType: String? }
