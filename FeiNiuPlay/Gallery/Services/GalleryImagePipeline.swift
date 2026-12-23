import Foundation
import UIKit

/// Cover thumbnails use RAM + bounded 1 GB disk cache.
/// Full-resolution reading pages use PURE RAM (`NSCache`) only — never written to flash storage.
/// Both pipelines pre-decompress bitmaps off the main thread via `byPreparingForDisplay()`
/// so 120Hz ProMotion scrolling stays silky smooth with zero main-thread decode hitching.
final class GalleryImagePipeline {
    static let shared = GalleryImagePipeline()

    private let thumbRamCache = NSCache<NSString, UIImage>()
    private let pageRamCache = NSCache<NSString, UIImage>()
    private let aspectLock = NSLock()
    private var aspectRatioMap: [String: CGFloat] = [:]
    private let thumbDiskDir: URL
    private let ioQueue = DispatchQueue(label: "com.wnxdzh.feiniuplay.gallerythumb", qos: .utility)
    private let maxThumbDiskBytes: Int64 = 1024 * 1024 * 1024 // 1 GB cap for cover thumbnails only

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    private init() {
        thumbRamCache.countLimit = 240
        thumbRamCache.totalCostLimit = 80 * 1024 * 1024

        pageRamCache.countLimit = 18
        pageRamCache.totalCostLimit = 280 * 1024 * 1024

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        thumbDiskDir = caches.appendingPathComponent("FeiNiuGalleryThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbDiskDir, withIntermediateDirectories: true)
    }

    private func cacheKey(for url: URL) -> String {
        let data = Data(url.absoluteString.utf8)
        var hash: UInt64 = 14695981039346656037
        for b in data {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    func cachedThumb(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        return thumbRamCache.object(forKey: cacheKey(for: url) as NSString)
    }

    func cachedPage(for url: URL) -> UIImage? {
        pageRamCache.object(forKey: url.absoluteString as NSString)
    }

    func cachedAspectRatio(for url: URL) -> CGFloat? {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return aspectRatioMap[url.absoluteString]
    }

    private func recordAspectRatio(for url: URL, image: UIImage) {
        guard image.size.height > 0, image.size.width > 0 else { return }
        let ratio = image.size.width / image.size.height
        aspectLock.lock()
        aspectRatioMap[url.absoluteString] = ratio
        aspectLock.unlock()
    }

    func loadThumbnail(url: URL, authHeaders: [String: String]) async -> UIImage? {
        let key = cacheKey(for: url) as NSString
        if let hit = thumbRamCache.object(forKey: key) {
            return hit
        }

        let diskFile = thumbDiskDir.appendingPathComponent("\(key).img")
        if let diskData = try? Data(contentsOf: diskFile), let raw = UIImage(data: diskData) {
            let prepared = await raw.byPreparingForDisplay() ?? raw
            thumbRamCache.setObject(prepared, forKey: key, cost: diskData.count)
            return prepared
        }

        var req = URLRequest(url: url)
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let raw = UIImage(data: data) else {
                return nil
            }
            let prepared = await raw.byPreparingForDisplay() ?? raw
            thumbRamCache.setObject(prepared, forKey: key, cost: data.count)
            ioQueue.async { [weak self] in
                guard let self else { return }
                try? data.write(to: diskFile, options: .atomic)
                self.trimThumbDiskIfNeeded()
            }
            return prepared
        } catch {
            return nil
        }
    }

    /// Loads and pre-decompresses a full-resolution reading page strictly into RAM (`pageRamCache`).
    func loadFullPageInMemory(url: URL, authHeaders: [String: String]) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = pageRamCache.object(forKey: key) {
            recordAspectRatio(for: url, image: hit)
            return hit
        }
        var req = URLRequest(url: url)
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let raw = UIImage(data: data) else {
                return nil
            }
            let prepared = await raw.byPreparingForDisplay() ?? raw
            recordAspectRatio(for: url, image: prepared)
            let cost = Int(prepared.size.width * prepared.size.height * prepared.scale * prepared.scale * 4)
            pageRamCache.setObject(prepared, forKey: key, cost: max(cost, data.count))
            return prepared
        } catch {
            return nil
        }
    }

    func fetchRawImageData(url: URL, authHeaders: [String: String]) async -> Data? {
        var req = URLRequest(url: url)
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    func clearPageRAMCache() {
        pageRamCache.removeAllObjects()
    }

    func clearThumbCache() {
        thumbRamCache.removeAllObjects()
        ioQueue.async { [thumbDiskDir] in
            try? FileManager.default.removeItem(at: thumbDiskDir)
            try? FileManager.default.createDirectory(at: thumbDiskDir, withIntermediateDirectories: true)
        }
    }

    func thumbDiskUsageBytes() -> Int64 {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: thumbDiskDir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        ) else { return 0 }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    private func trimThumbDiskIfNeeded() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: thumbDiskDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentAccessDateKey],
            options: .skipsHiddenFiles
        ) else { return }

        var entries: [(URL, Int64, Date)] = []
        var total: Int64 = 0
        for u in urls {
            let vals = try? u.resourceValues(forKeys: [.fileSizeKey, .contentAccessDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentAccessDate ?? .distantPast
            total += sz
            entries.append((u, sz, dt))
        }
        guard total > maxThumbDiskBytes else { return }
        entries.sort { $0.2 < $1.2 }
        for (u, sz, _) in entries {
            try? FileManager.default.removeItem(at: u)
            total -= sz
            if total <= maxThumbDiskBytes * 8 / 10 { break }
        }
    }
}
