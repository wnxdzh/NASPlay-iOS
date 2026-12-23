import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum StreamCacheURLRewrite {
    static let schemePrefix = "fnstream-"

    static func cacheURL(for originalURL: URL) -> URL? {
        guard !originalURL.isFileURL else { return nil }
        guard let scheme = originalURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        if originalURL.pathExtension.lowercased() == "m3u8" {
            return nil
        }
        let prefix = "\(scheme)://"
        let raw = originalURL.absoluteString
        guard raw.lowercased().hasPrefix(prefix) else { return nil }
        let rest = raw.dropFirst(prefix.count)
        return URL(string: "\(schemePrefix)\(scheme)://\(rest)")
    }

    static func originalURL(for customURL: URL) -> URL? {
        guard let scheme = customURL.scheme?.lowercased(),
              scheme.hasPrefix(schemePrefix) else {
            return nil
        }
        let targetScheme = String(scheme.dropFirst(schemePrefix.count))
        guard targetScheme == "http" || targetScheme == "https" else { return nil }
        let prefix = "\(scheme)://"
        let raw = customURL.absoluteString
        guard raw.lowercased().hasPrefix(prefix) else { return nil }
        let rest = raw.dropFirst(prefix.count)
        return URL(string: "\(targetScheme)://\(rest)")
    }
}

struct StreamHTTPMetadata: Codable, Equatable, Sendable {
    let totalLength: Int64
    let contentUTI: String
    let isByteRangeSupported: Bool
    var lastAccess: TimeInterval

    static func resolvedUTI(from mimeType: String?) -> String {
        let clean = (mimeType ?? "")
            .split(separator: ";")
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if clean.isEmpty || clean == "application/octet-stream" || clean == "binary/octet-stream" {
            return UTType.mpeg4Movie.identifier
        }
        if let uti = UTType(mimeType: clean), uti.conforms(to: .movie) || uti.conforms(to: .audiovisualContent) {
            return uti.identifier
        }
        if clean.contains("quicktime") {
            return UTType.quickTimeMovie.identifier
        }
        return UTType.mpeg4Movie.identifier
    }

    static func parseProbeResponse(_ response: HTTPURLResponse) -> StreamHTTPMetadata? {
        let status = response.statusCode
        guard (200...299).contains(status) else { return nil }

        var total: Int64 = 0
        var rangeSupported = false

        let acceptRanges = (response.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
        if acceptRanges.contains("bytes") {
            rangeSupported = true
        }

        if status == 206, let cr = response.value(forHTTPHeaderField: "Content-Range") {
            rangeSupported = true
            if let slashIdx = cr.lastIndex(of: "/") {
                let tail = cr[cr.index(after: slashIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = Int64(tail), parsed > 0 {
                    total = parsed
                }
            }
        }
        if total <= 0, let clStr = response.value(forHTTPHeaderField: "Content-Length"),
           let cl = Int64(clStr.trimmingCharacters(in: .whitespacesAndNewlines)), cl > 0 {
            total = cl
        } else if total <= 0, response.expectedContentLength > 0 {
            total = response.expectedContentLength
        }

        guard total > 0 else { return nil }
        let uti = resolvedUTI(from: response.value(forHTTPHeaderField: "Content-Type") ?? response.mimeType)
        return StreamHTTPMetadata(
            totalLength: total,
            contentUTI: uti,
            isByteRangeSupported: rangeSupported,
            lastAccess: Date().timeIntervalSince1970
        )
    }
}

final class StreamingCacheStore: @unchecked Sendable {
    let directoryURL: URL
    let maxTotalBytes: Int64
    let maxSingleFileBytes: Int64
    private let queue = DispatchQueue(label: "com.wnxdzh.feiniuplay.streamcache.store")
    private var inUseCounts: [String: Int] = [:]

    init(
        directoryURL: URL? = nil,
        maxTotalBytes: Int64 = 1_200 * 1024 * 1024,
        maxSingleFileBytes: Int64 = 550 * 1024 * 1024
    ) {
        let baseDir = directoryURL ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("StreamTemp", isDirectory: true)
        self.directoryURL = baseDir
        self.maxTotalBytes = maxTotalBytes
        self.maxSingleFileBytes = maxSingleFileBytes

        var url = baseDir
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)

        cleanStaleParts()
    }

    static func cacheKey(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func finalFileURL(forKey key: String) -> URL {
        directoryURL.appendingPathComponent("\(key).mp4")
    }

    func partFileURL(forKey key: String, sessionID: String) -> URL {
        directoryURL.appendingPathComponent("\(key)-\(sessionID).part")
    }

    func metaFileURL(forKey key: String) -> URL {
        directoryURL.appendingPathComponent("\(key).meta.json")
    }

    func markInUse(_ key: String) {
        queue.sync {
            inUseCounts[key, default: 0] += 1
        }
    }

    func unmarkInUse(_ key: String) {
        queue.sync {
            let next = (inUseCounts[key] ?? 0) - 1
            if next <= 0 {
                inUseCounts.removeValue(forKey: key)
            } else {
                inUseCounts[key] = next
            }
        }
    }

    func completedFile(forKey key: String) -> (fileURL: URL, metadata: StreamHTTPMetadata)? {
        queue.sync {
            let finalURL = finalFileURL(forKey: key)
            let metaURL = metaFileURL(forKey: key)
            guard FileManager.default.fileExists(atPath: finalURL.path),
                  let data = try? Data(contentsOf: metaURL),
                  var meta = try? JSONDecoder().decode(StreamHTTPMetadata.self, from: data),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path),
                  let fileSize = attrs[.size] as? Int64,
                  fileSize > 0,
                  fileSize == meta.totalLength else {
                return nil
            }
            meta.lastAccess = Date().timeIntervalSince1970
            if let updated = try? JSONEncoder().encode(meta) {
                try? updated.write(to: metaURL, options: .atomic)
            }
            return (finalURL, meta)
        }
    }

    func promotePart(partURL: URL, forKey key: String, metadata: StreamHTTPMetadata) -> Bool {
        queue.sync {
            let finalURL = finalFileURL(forKey: key)
            let metaURL = metaFileURL(forKey: key)
            guard FileManager.default.fileExists(atPath: partURL.path) else { return false }
            try? FileManager.default.removeItem(at: finalURL)
            do {
                try FileManager.default.moveItem(at: partURL, to: finalURL)
                var meta = metadata
                meta.lastAccess = Date().timeIntervalSince1970
                let encoded = try JSONEncoder().encode(meta)
                try encoded.write(to: metaURL, options: .atomic)
                evictIfNeededLocked(reservingBytes: 0)
                return true
            } catch {
                try? FileManager.default.removeItem(at: partURL)
                return false
            }
        }
    }

    func reserveSpace(forBytes bytesNeeded: Int64) {
        queue.sync {
            evictIfNeededLocked(reservingBytes: min(bytesNeeded, maxSingleFileBytes))
        }
    }

    func removeEntry(forKey key: String) {
        queue.sync {
            removeEntryLocked(key)
        }
    }

    private func cleanStaleParts() {
        queue.sync {
            guard let items = try? FileManager.default.contentsOfDirectory(at: self.directoryURL, includingPropertiesForKeys: nil) else {
                return
            }
            for item in items where item.pathExtension == "part" {
                try? FileManager.default.removeItem(at: item)
            }
            self.evictIfNeededLocked(reservingBytes: 0)
        }
    }

    private func removeEntryLocked(_ key: String) {
        try? FileManager.default.removeItem(at: finalFileURL(forKey: key))
        try? FileManager.default.removeItem(at: metaFileURL(forKey: key))
    }

    private func evictIfNeededLocked(reservingBytes: Int64) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else {
            return
        }

        struct CachedItem {
            let key: String
            let size: Int64
            let lastAccess: TimeInterval
        }

        var entries: [CachedItem] = []
        var totalSize: Int64 = 0

        for url in urls where url.pathExtension == "mp4" {
            let key = url.deletingPathExtension().lastPathComponent
            let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(attrs?.fileSize ?? 0)
            totalSize += sz

            let metaURL = metaFileURL(forKey: key)
            var lastAccess = (attrs?.contentModificationDate ?? .distantPast).timeIntervalSince1970
            if let data = try? Data(contentsOf: metaURL),
               let meta = try? JSONDecoder().decode(StreamHTTPMetadata.self, from: data) {
                lastAccess = meta.lastAccess
            }
            entries.append(CachedItem(key: key, size: sz, lastAccess: lastAccess))
        }

        if totalSize + reservingBytes <= maxTotalBytes {
            return
        }

        for entry in entries.sorted(by: { $0.lastAccess < $1.lastAccess }) {
            if totalSize + reservingBytes <= maxTotalBytes { break }
            if (inUseCounts[entry.key] ?? 0) > 0 { continue }
            removeEntryLocked(entry.key)
            totalSize -= entry.size
        }
    }
}

final class StreamingAssetSession: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private let originalURL: URL
    private let key: String
    private let sessionPartURL: URL
    private let store: StreamingCacheStore
    private let queue: DispatchQueue
    private let onProgress: (@MainActor @Sendable (Double) -> Void)?
    private(set) var latestProgress: Double = 0

    private var urlSession: URLSession!
    private var metadata: StreamHTTPMetadata?
    private var probeTask: URLSessionDataTask?
    private var isTornDown = false

    private var isFullDownloadEnabled: Bool
    private var sequentialTask: URLSessionDataTask?
    private var sequentialWriteHandle: FileHandle?
    private var contiguousBytes: Int64 = 0
    private var isComplete = false

    private var pendingMetaRequests: [AVAssetResourceLoadingRequest] = []
    private var waitingSequentialRequests: [AVAssetResourceLoadingRequest] = []
    private var onDemandTasks: [Int: (request: AVAssetResourceLoadingRequest, task: URLSessionDataTask)] = [:]

    private var probeBuffer = Data()
    private var probeHTTPResponse: HTTPURLResponse?
    private var probeEarlyMetadata: StreamHTTPMetadata?
    private var lastProgressEmit: ContinuousClock.Instant?

    init(
        originalURL: URL,
        store: StreamingCacheStore,
        fullDownloadEnabled: Bool,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) {
        self.originalURL = originalURL
        self.key = StreamingCacheStore.cacheKey(for: originalURL)
        self.store = store
        self.sessionPartURL = store.partFileURL(forKey: self.key, sessionID: String(UUID().uuidString.prefix(8)))
        self.queue = DispatchQueue(label: "com.wnxdzh.feiniuplay.streamcache.\(self.key.prefix(8))")
        self.isFullDownloadEnabled = fullDownloadEnabled
        self.onProgress = onProgress
        super.init()

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 600
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.urlSession = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)

        store.markInUse(key)
        if let cached = store.completedFile(forKey: key) {
            self.metadata = cached.metadata
            self.contiguousBytes = cached.metadata.totalLength
            self.isComplete = true
            self.latestProgress = 1.0
            emitProgress(1.0, force: true)
        }
    }

    func setFullDownloadEnabled(_ enabled: Bool) {
        queue.async {
            guard !self.isTornDown, self.isFullDownloadEnabled != enabled else { return }
            self.isFullDownloadEnabled = enabled
            if enabled {
                if self.isComplete {
                    self.emitProgress(1.0, force: true)
                } else {
                    self.startSequentialDownloadIfEligibleLocked()
                }
            } else {
                self.sequentialTask?.cancel()
                self.sequentialTask = nil
                self.closeWriteHandleLocked()
            }
        }
    }

    func tearDown() {
        queue.async {
            guard !self.isTornDown else { return }
            self.isTornDown = true
            self.probeTask?.cancel()
            self.probeTask = nil
            self.sequentialTask?.cancel()
            self.sequentialTask = nil
            self.closeWriteHandleLocked()

            for req in self.pendingMetaRequests where !req.isFinished && !req.isCancelled {
                req.finishLoading(with: URLError(.cancelled))
            }
            self.pendingMetaRequests.removeAll()

            for req in self.waitingSequentialRequests where !req.isFinished && !req.isCancelled {
                req.finishLoading(with: URLError(.cancelled))
            }
            self.waitingSequentialRequests.removeAll()

            for (_, entry) in self.onDemandTasks {
                entry.task.cancel()
                if !entry.request.isFinished && !entry.request.isCancelled {
                    entry.request.finishLoading(with: URLError(.cancelled))
                }
            }
            self.onDemandTasks.removeAll()
            self.urlSession.invalidateAndCancel()
            try? FileManager.default.removeItem(at: self.sessionPartURL)
            self.store.unmarkInUse(self.key)
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        queue.async {
            guard !self.isTornDown else {
                loadingRequest.finishLoading(with: URLError(.cancelled))
                return
            }
            if self.metadata == nil {
                self.pendingMetaRequests.append(loadingRequest)
                self.startProbeIfNeededLocked()
                return
            }
            self.processRequestLocked(loadingRequest)
        }
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        queue.async {
            self.pendingMetaRequests.removeAll { $0 === loadingRequest }
            self.waitingSequentialRequests.removeAll { $0 === loadingRequest }
            if let match = self.onDemandTasks.first(where: { $0.value.request === loadingRequest }) {
                self.onDemandTasks.removeValue(forKey: match.key)
                match.value.task.cancel()
            }
        }
    }

    // MARK: - Metadata Probe & Sequential Download

    private func startProbeIfNeededLocked() {
        guard probeTask == nil, metadata == nil else { return }
        probeBuffer.removeAll(keepingCapacity: false)
        probeHTTPResponse = nil
        probeEarlyMetadata = nil

        var req = URLRequest(url: originalURL)
        req.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        let task = urlSession.dataTask(with: req)
        probeTask = task
        task.resume()
    }

    private func startSequentialDownloadIfEligibleLocked() {
        guard isFullDownloadEnabled,
              !isTornDown,
              !isComplete,
              sequentialTask == nil,
              let meta = metadata,
              meta.isByteRangeSupported,
              meta.totalLength > 0,
              meta.totalLength <= store.maxSingleFileBytes else {
            return
        }

        if contiguousBytes >= meta.totalLength {
            finishPartPromotionLocked(meta: meta)
            return
        }

        let partURL = sessionPartURL
        if !FileManager.default.fileExists(atPath: partURL.path) {
            store.reserveSpace(forBytes: meta.totalLength)
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
            contiguousBytes = 0
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: partURL.path),
                  let actualSize = attrs[.size] as? Int64 {
            contiguousBytes = min(contiguousBytes, actualSize)
        }

        if sequentialWriteHandle == nil {
            sequentialWriteHandle = try? FileHandle(forUpdating: partURL)
            _ = try? sequentialWriteHandle?.seek(toOffset: UInt64(max(0, contiguousBytes)))
        }

        var req = URLRequest(url: originalURL)
        req.setValue("bytes=\(contiguousBytes)-", forHTTPHeaderField: "Range")
        let task = urlSession.dataTask(with: req)
        sequentialTask = task
        task.resume()
    }

    private func finishPartPromotionLocked(meta: StreamHTTPMetadata) {
        closeWriteHandleLocked()
        if store.promotePart(partURL: sessionPartURL, forKey: key, metadata: meta) {
            isComplete = true
            contiguousBytes = meta.totalLength
            emitProgress(1.0, force: true)
            drainWaitingRequestsLocked()
        }
    }

    private func closeWriteHandleLocked() {
        try? sequentialWriteHandle?.synchronize()
        try? sequentialWriteHandle?.close()
        sequentialWriteHandle = nil
    }

    private func emitProgress(_ ratio: Double, force: Bool = false) {
        let clamped = min(1.0, max(0.0, ratio))
        latestProgress = clamped
        guard let onProgress else { return }
        let now = ContinuousClock.now
        if !force, let last = lastProgressEmit {
            let elapsed = last.duration(to: now)
            let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
            if ms < 140 { return }
        }
        lastProgressEmit = now
        Task { @MainActor in
            onProgress(clamped)
        }
    }

    // MARK: - Request Serving

    private func processRequestLocked(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard let meta = metadata else { return }
        if loadingRequest.isCancelled || loadingRequest.isFinished { return }

        if let info = loadingRequest.contentInformationRequest {
            info.contentType = meta.contentUTI
            info.contentLength = meta.totalLength
            info.isByteRangeAccessSupported = meta.isByteRangeSupported
            if !meta.isByteRangeSupported || loadingRequest.dataRequest == nil {
                if loadingRequest.dataRequest == nil {
                    loadingRequest.finishLoading()
                    return
                }
            }
        }

        guard let dataReq = loadingRequest.dataRequest else {
            loadingRequest.finishLoading()
            return
        }

        if isFullDownloadEnabled {
            startSequentialDownloadIfEligibleLocked()
        }

        if dataReq.currentOffset < contiguousBytes {
            feedFromDiskLocked(loadingRequest, upToChunkLimit: 1_048_576)
            return
        }

        // Request starts at/past contiguous frontier
        let nearSequentialFrontier = dataReq.currentOffset <= contiguousBytes + 512 * 1024
        if sequentialTask != nil && nearSequentialFrontier {
            if !waitingSequentialRequests.contains(where: { $0 === loadingRequest }) {
                waitingSequentialRequests.append(loadingRequest)
            }
            return
        }

        launchOnDemandRangeTaskLocked(for: loadingRequest, meta: meta)
    }

    private func feedFromDiskLocked(_ loadingRequest: AVAssetResourceLoadingRequest, upToChunkLimit budgetBytes: Int) {
        guard !isTornDown, let meta = metadata, let dataReq = loadingRequest.dataRequest else { return }
        if loadingRequest.isCancelled || loadingRequest.isFinished { return }

        let targetEnd: Int64 = dataReq.requestsAllDataToEndOfResource
            ? meta.totalLength
            : min(meta.totalLength, dataReq.requestedOffset + Int64(dataReq.requestedLength))

        let fileURL = isComplete ? store.finalFileURL(forKey: key) : sessionPartURL
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            if let meta = metadata, !loadingRequest.isCancelled {
                launchOnDemandRangeTaskLocked(for: loadingRequest, meta: meta)
            }
            return
        }
        defer { try? handle.close() }

        var sentInBatch = 0
        let sliceSize = 256 * 1024
        while !loadingRequest.isCancelled && !isTornDown {
            let cur = dataReq.currentOffset
            let availLimit = min(targetEnd, isComplete ? meta.totalLength : contiguousBytes)
            if cur >= targetEnd {
                loadingRequest.finishLoading()
                return
            }
            if cur >= availLimit {
                break
            }
            let remainingBudget = budgetBytes - sentInBatch
            if remainingBudget <= 0 {
                // Yield briefly so AVFoundation can cancel if forward buffer is already saturated
                queue.async {
                    guard !self.isTornDown, !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
                    self.processRequestLocked(loadingRequest)
                }
                return
            }
            let readLen = Int(min(Int64(sliceSize), min(Int64(remainingBudget), availLimit - cur)))
            if readLen <= 0 { break }
            do {
                try handle.seek(toOffset: UInt64(cur))
                let chunk = try handle.read(upToCount: readLen) ?? Data()
                if chunk.isEmpty { break }
                dataReq.respond(with: chunk)
                sentInBatch += chunk.count
            } catch {
                break
            }
        }

        if loadingRequest.isCancelled { return }
        if dataReq.currentOffset >= targetEnd {
            loadingRequest.finishLoading()
            return
        }
        if !isComplete {
            if sequentialTask != nil && dataReq.currentOffset <= contiguousBytes + 512 * 1024 {
                if !waitingSequentialRequests.contains(where: { $0 === loadingRequest }) {
                    waitingSequentialRequests.append(loadingRequest)
                }
            } else {
                launchOnDemandRangeTaskLocked(for: loadingRequest, meta: meta)
            }
        } else {
            loadingRequest.finishLoading()
        }
    }

    private func drainWaitingRequestsLocked() {
        guard !waitingSequentialRequests.isEmpty else { return }
        let items = waitingSequentialRequests
        waitingSequentialRequests.removeAll()
        for req in items {
            if !req.isCancelled && !req.isFinished {
                processRequestLocked(req)
            }
        }
    }

    private func launchOnDemandRangeTaskLocked(for loadingRequest: AVAssetResourceLoadingRequest, meta: StreamHTTPMetadata) {
        guard !isTornDown, let dataReq = loadingRequest.dataRequest else { return }
        let start = dataReq.currentOffset
        let end = dataReq.requestsAllDataToEndOfResource
            ? meta.totalLength - 1
            : min(meta.totalLength - 1, dataReq.requestedOffset + Int64(dataReq.requestedLength) - 1)
        guard start <= end else {
            loadingRequest.finishLoading()
            return
        }

        var req = URLRequest(url: originalURL)
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        let task = urlSession.dataTask(with: req)
        onDemandTasks[task.taskIdentifier] = (loadingRequest, task)
        task.resume()
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        queue.async {
            guard !self.isTornDown else {
                completionHandler(.cancel)
                return
            }
            if dataTask === self.probeTask {
                guard let http = response as? HTTPURLResponse else {
                    completionHandler(.cancel)
                    return
                }
                self.probeHTTPResponse = http
                if http.statusCode != 206 {
                    // Server ignored Range probe: capture headers and cancel immediately to avoid buffering whole file into RAM
                    self.probeEarlyMetadata = StreamHTTPMetadata.parseProbeResponse(http)
                    completionHandler(.cancel)
                    return
                }
                completionHandler(.allow)
                return
            }
            if dataTask === self.sequentialTask {
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    completionHandler(.cancel)
                    return
                }
                completionHandler(.allow)
                return
            }
            if let entry = self.onDemandTasks[dataTask.taskIdentifier] {
                if let http = response as? HTTPURLResponse {
                    guard (200...299).contains(http.statusCode) else {
                        self.onDemandTasks.removeValue(forKey: dataTask.taskIdentifier)
                        if !entry.request.isCancelled && !entry.request.isFinished {
                            entry.request.finishLoading(with: URLError(.badServerResponse))
                        }
                        completionHandler(.cancel)
                        return
                    }
                }
                completionHandler(.allow)
                return
            }
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async {
            guard !self.isTornDown else { return }
            if dataTask === self.probeTask {
                if self.probeBuffer.count < 131_072 {
                    self.probeBuffer.append(data)
                }
                return
            }
            if dataTask === self.sequentialTask {
                guard !data.isEmpty, let meta = self.metadata else { return }
                do {
                    try self.sequentialWriteHandle?.seek(toOffset: UInt64(self.contiguousBytes))
                    try self.sequentialWriteHandle?.write(contentsOf: data)
                    self.contiguousBytes = min(meta.totalLength, self.contiguousBytes + Int64(data.count))
                    self.emitProgress(Double(self.contiguousBytes) / Double(meta.totalLength))
                    self.drainWaitingRequestsLocked()
                } catch {
                    self.sequentialTask?.cancel()
                    self.sequentialTask = nil
                    self.closeWriteHandleLocked()
                }
                return
            }
            if let entry = self.onDemandTasks[dataTask.taskIdentifier] {
                let loadingReq = entry.request
                if loadingReq.isCancelled || loadingReq.isFinished {
                    self.onDemandTasks.removeValue(forKey: dataTask.taskIdentifier)
                    dataTask.cancel()
                    return
                }
                loadingReq.dataRequest?.respond(with: data)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async {
            guard !self.isTornDown else { return }
            if task === self.probeTask {
                self.probeTask = nil
                let resolvedParsed: StreamHTTPMetadata? = {
                    if let early = self.probeEarlyMetadata {
                        return early
                    }
                    guard error == nil, let http = self.probeHTTPResponse else { return nil }
                    return StreamHTTPMetadata.parseProbeResponse(http)
                }()
                guard let parsed = resolvedParsed else {
                    let err = error ?? URLError(.badServerResponse)
                    let pending = self.pendingMetaRequests
                    self.pendingMetaRequests.removeAll()
                    for req in pending where !req.isCancelled && !req.isFinished {
                        req.finishLoading(with: err)
                    }
                    return
                }

                self.metadata = parsed
                // Seed initial probed bytes (0..<64KB) straight to .part so probe ranges finish immediately
                if parsed.isByteRangeSupported && parsed.totalLength <= self.store.maxSingleFileBytes && !self.probeBuffer.isEmpty {
                    let partURL = self.sessionPartURL
                    self.store.reserveSpace(forBytes: parsed.totalLength)
                    try? FileManager.default.removeItem(at: partURL)
                    let seed = Data(self.probeBuffer.prefix(Int(min(Int64(self.probeBuffer.count), parsed.totalLength))))
                    try? seed.write(to: partURL)
                    self.contiguousBytes = Int64(seed.count)
                    self.emitProgress(Double(self.contiguousBytes) / Double(parsed.totalLength))
                    if self.contiguousBytes >= parsed.totalLength {
                        self.finishPartPromotionLocked(meta: parsed)
                    }
                }
                self.probeBuffer.removeAll(keepingCapacity: false)

                let pending = self.pendingMetaRequests
                self.pendingMetaRequests.removeAll()
                for req in pending {
                    self.processRequestLocked(req)
                }
                if self.isFullDownloadEnabled && !self.isComplete {
                    self.startSequentialDownloadIfEligibleLocked()
                }
                return
            }

            if task === self.sequentialTask {
                self.sequentialTask = nil
                guard let meta = self.metadata else { return }
                if error == nil && self.contiguousBytes >= meta.totalLength {
                    self.finishPartPromotionLocked(meta: meta)
                } else {
                    self.closeWriteHandleLocked()
                    // Any waiting requests left if download aborted fall back cleanly to on-demand
                    let waiters = self.waitingSequentialRequests
                    self.waitingSequentialRequests.removeAll()
                    for req in waiters where !req.isCancelled && !req.isFinished {
                        self.launchOnDemandRangeTaskLocked(for: req, meta: meta)
                    }
                }
                return
            }

            if let entry = self.onDemandTasks.removeValue(forKey: task.taskIdentifier) {
                let loadingReq = entry.request
                guard !loadingReq.isCancelled && !loadingReq.isFinished else { return }
                if let error {
                    loadingReq.finishLoading(with: error)
                } else {
                    loadingReq.finishLoading()
                }
            }
        }
    }
}

final class StreamingTempVideoCache: Sendable {
    static let shared = StreamingTempVideoCache()
    let store: StreamingCacheStore

    init(store: StreamingCacheStore = StreamingCacheStore()) {
        self.store = store
    }

    func prepareAsset(
        for url: URL,
        fullDownloadEnabled: Bool,
        onProgress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) -> (asset: AVURLAsset, session: StreamingAssetSession?) {
        guard let customURL = StreamCacheURLRewrite.cacheURL(for: url) else {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
            return (asset, nil)
        }
        let session = StreamingAssetSession(
            originalURL: url,
            store: store,
            fullDownloadEnabled: fullDownloadEnabled,
            onProgress: onProgress
        )
        let asset = AVURLAsset(url: customURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        asset.resourceLoader.setDelegate(session, queue: DispatchQueue.global(qos: .userInitiated))
        return (asset, session)
    }
}
