import Foundation
import ImageIO
import UIKit

/// Cover thumbnails use RAM + bounded 1 GB disk cache.
/// Full-resolution / strip reading pages use PURE RAM (`NSCache`) only — never written to flash storage.
/// Strip images are decoded directly to screen-friendly pixel bounds via `CGImageSourceCreateThumbnailAtIndex`
/// off the main thread so RAM holds 50+ pages at once and 120Hz ProMotion scrolling stays locked at 120fps.
final class GalleryImagePipeline {
    static let shared = GalleryImagePipeline()

    private let thumbRamCache = NSCache<NSString, UIImage>()
    private let pageRamCache = NSCache<NSString, UIImage>()
    private let aspectLock = NSLock()
    private var aspectRatioMap: [String: CGFloat] = [:]
    private let inFlightLock = NSLock()
    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]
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
        thumbRamCache.countLimit = 280
        thumbRamCache.totalCostLimit = 90 * 1024 * 1024

        // ~6-10 MB per 1440px-wide pre-decoded bitmap -> holds 40-60 pages in RAM cleanly
        pageRamCache.countLimit = 64
        pageRamCache.totalCostLimit = 320 * 1024 * 1024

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

    private func pageCacheKey(for url: URL, maxPixelSize: CGFloat?) -> NSString {
        if let maxPixelSize, maxPixelSize > 0 {
            return "\(url.absoluteString)#w\(Int(maxPixelSize))" as NSString
        }
        return url.absoluteString as NSString
    }

    func cachedThumb(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        return thumbRamCache.object(forKey: cacheKey(for: url) as NSString)
    }

    func cachedPage(for url: URL, maxPixelSize: CGFloat? = 1440) -> UIImage? {
        pageRamCache.object(forKey: pageCacheKey(for: url, maxPixelSize: maxPixelSize))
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

    nonisolated private static func decodeDownsampledImage(data: Data, maxPixelSize: CGFloat?) -> UIImage? {
        guard let maxPixelSize, maxPixelSize > 0,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return UIImage(cgImage: cgImg)
        }
        return UIImage(data: data)
    }

    func loadThumbnail(url: URL, authHeaders: [String: String]) async -> UIImage? {
        let key = cacheKey(for: url) as NSString
        if let hit = thumbRamCache.object(forKey: key) {
            return hit
        }

        let diskFile = thumbDiskDir.appendingPathComponent("\(key).img")
        if let diskData = try? Data(contentsOf: diskFile) {
            if let decoded = Self.decodeDownsampledImage(data: diskData, maxPixelSize: 640) {
                thumbRamCache.setObject(decoded, forKey: key, cost: diskData.count)
                return decoded
            }
        }

        var req = URLRequest(url: url)
        for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let decoded = Self.decodeDownsampledImage(data: data, maxPixelSize: 640) else {
                return nil
            }
            thumbRamCache.setObject(decoded, forKey: key, cost: data.count)
            ioQueue.async { [weak self] in
                guard let self else { return }
                try? data.write(to: diskFile, options: .atomic)
                self.trimThumbDiskIfNeeded()
            }
            return decoded
        } catch {
            return nil
        }
    }

    /// Loads and pre-decompresses a reading page strictly into RAM (`pageRamCache`) off the main thread.
    /// Deduplicates concurrent prefetch + visible-cell requests for the same URL.
    func loadFullPageInMemory(url: URL, authHeaders: [String: String], maxPixelSize: CGFloat? = 1440) async -> UIImage? {
        let key = pageCacheKey(for: url, maxPixelSize: maxPixelSize)
        if let hit = pageRamCache.object(forKey: key) {
            recordAspectRatio(for: url, image: hit)
            return hit
        }

        let keyStr = key as String
        let task: Task<UIImage?, Never> = {
            inFlightLock.lock()
            defer { inFlightLock.unlock() }
            if let existing = inFlightTasks[keyStr] {
                return existing
            }
            let created = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
                guard let self else { return nil }
                defer {
                    self.inFlightLock.lock()
                    self.inFlightTasks.removeValue(forKey: keyStr)
                    self.inFlightLock.unlock()
                }
                var req = URLRequest(url: url)
                for (k, v) in authHeaders { req.setValue(v, forHTTPHeaderField: k) }
                do {
                    let (data, resp) = try await self.session.data(for: req)
                    guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                          let decoded = Self.decodeDownsampledImage(data: data, maxPixelSize: maxPixelSize) else {
                        return nil
                    }
                    let finalImg: UIImage
                    if maxPixelSize == nil {
                        finalImg = await decoded.byPreparingForDisplay() ?? decoded
                    } else {
                        finalImg = decoded
                    }
                    self.recordAspectRatio(for: url, image: finalImg)
                    let cost = Int(finalImg.size.width * finalImg.size.height * finalImg.scale * finalImg.scale * 4)
                    self.pageRamCache.setObject(finalImg, forKey: key, cost: max(cost, 1024))
                    return finalImg
                } catch {
                    return nil
                }
            }
            inFlightTasks[keyStr] = created
            return created
        }()

        return await task.value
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
