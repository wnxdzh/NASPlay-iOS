import AVFoundation
import Combine
import Foundation

@MainActor
final class VideoPlayerPool: ObservableObject {
    final class Slot {
        let videoId: Int
        let url: URL
        let player: AVPlayer
        let cacheSession: StreamingAssetSession?
        var endObserver: NSObjectProtocol?
        var statusObservation: NSKeyValueObservation?
        var timeControlObservation: NSKeyValueObservation?
        var timeObserverToken: Any?

        init(videoId: Int, url: URL, player: AVPlayer, cacheSession: StreamingAssetSession? = nil) {
            self.videoId = videoId
            self.url = url
            self.player = player
            self.cacheSession = cacheSession
        }

        func detachActiveObservers() {
            if let token = timeObserverToken {
                player.removeTimeObserver(token)
                timeObserverToken = nil
            }
            statusObservation?.invalidate()
            statusObservation = nil
            timeControlObservation?.invalidate()
            timeControlObservation = nil
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
                self.endObserver = nil
            }
        }

        func tearDown() {
            detachActiveObservers()
            player.pause()
            player.currentItem?.cancelPendingSeeks()
            cacheSession?.tearDown()
            player.currentItem?.asset.cancelLoading()
            player.replaceCurrentItem(with: nil)
        }
    }

    @Published private(set) var activeVideoId: Int?
    @Published var isMuted: Bool = false {
        didSet {
            for slot in slots.values {
                slot.player.isMuted = isMuted
                slot.player.volume = 1.0
            }
        }
    }
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isUserPaused: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var bufferedRatio: Double = 0
    @Published private(set) var tempCacheProgress: Double = 0
    @Published private(set) var isScrubbing: Bool = false
    @Published var basePlaybackRate: Float = 1.0 {
        didSet {
            applyEffectiveRateIfPlaying()
        }
    }
    @Published var longPressSpeedRate: Float = VideoScrubMath.savedLongPressRate {
        didSet {
            VideoScrubMath.saveLongPressRate(longPressSpeedRate)
            if isSpeedBoostActive {
                applyEffectiveRateIfPlaying()
            }
        }
    }
    @Published private(set) var isSpeedBoostActive: Bool = false

    var onProgressReport: ((Int, Double) -> Void)?

    private var slots: [Int: Slot] = [:]
    private var isFeedVisible: Bool = true
    private var lastReportedSecond: Int = -1
    private var wasPlayingBeforeScrub: Bool = false
    private var chasePreviewTarget: Double?
    private var lastDispatchedScrubTarget: Double = -1
    private var isPreviewSeekInFlight: Bool = false
    private var scrubGeneration: Int = 0
    private var neighborPrewarmTask: Task<Void, Never>?
    private var videoCacheProgress: [Int: Double] = [:]

    var effectiveRate: Float {
        isSpeedBoostActive ? longPressSpeedRate : basePlaybackRate
    }

    init() {
        AudioSessionCoordinator.shared.configureIfNeeded()
        AudioSessionCoordinator.shared.onInterruptionEndedShouldResume = { [weak self] in
            guard let self, self.isFeedVisible, !self.isUserPaused else { return }
            self.resumeCurrent()
        }
        AudioSessionCoordinator.shared.onRouteOldDeviceUnavailable = { [weak self] in
            self?.pauseByUser()
        }
    }

    func player(for videoId: Int) -> AVPlayer? {
        slots[videoId]?.player
    }

    /// Strictly bounded window size (at most 3 concurrent AVPlayers: previous, active, next).
    var activeSlotCount: Int {
        slots.count
    }

    func activate(
        video: VideoItem,
        neighbors: [VideoItem],
        baseURL: String,
        resumeTime: Double? = nil
    ) {
        AudioSessionCoordinator.shared.ensureActive()

        neighborPrewarmTask?.cancel()
        neighborPrewarmTask = nil

        if let prevId = activeVideoId, prevId != video.id, currentTime > 1.0 {
            onProgressReport?(prevId, currentTime)
        }

        if let prevId = activeVideoId, prevId != video.id, let oldSlot = slots[prevId] {
            oldSlot.detachActiveObservers()
            oldSlot.cacheSession?.setFullDownloadEnabled(false)
            oldSlot.player.pause()
        }

        let keepIds = Set([video.id] + neighbors.prefix(2).map(\.id))
        evictSlots(outside: keepIds)

        guard let streamURL = video.streamURL(baseURL: baseURL) else {
            activeVideoId = video.id
            isBuffering = false
            isPlaying = false
            return
        }

        let activeSlot = ensureSlot(videoId: video.id, url: streamURL, isPrimary: true)
        activeSlot.detachActiveObservers()

        activeVideoId = video.id
        isUserPaused = false
        isSpeedBoostActive = false
        lastReportedSecond = -1
        isScrubbing = false
        wasPlayingBeforeScrub = false
        chasePreviewTarget = nil
        lastDispatchedScrubTarget = -1
        isPreviewSeekInFlight = false
        scrubGeneration += 1
        currentTime = 0
        duration = Double(video.duration ?? 0)
        let initialCacheProg = videoCacheProgress[video.id] ?? 0
        tempCacheProgress = initialCacheProg
        bufferedRatio = initialCacheProg

        activeSlot.player.isMuted = isMuted
        activeSlot.player.volume = 1.0

        attachActiveObservers(to: activeSlot, fallbackDuration: Double(video.duration ?? 0))

        if let resumeTime,
           resumeTime > 3.0,
           (duration <= 0 || resumeTime < max(4.0, duration - 5.0)) {
            let target = CMTime(seconds: resumeTime, preferredTimescale: 600)
            activeSlot.player.seek(to: target, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
            currentTime = resumeTime
        } else if let item = activeSlot.player.currentItem,
                  item.currentTime().seconds > 0.4 {
            activeSlot.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        if isFeedVisible {
            playActiveSlot(activeSlot)
        } else {
            activeSlot.player.pause()
            isPlaying = false
        }

        // Delay lightweight neighbor pre-warming so the active opened video gets 100% startup bandwidth
        let targetId = video.id
        let neighborSnapshot = Array(neighbors.prefix(2))
        neighborPrewarmTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self, self.activeVideoId == targetId else { return }
            for neighbor in neighborSnapshot where neighbor.id != targetId {
                if let neighborURL = neighbor.streamURL(baseURL: baseURL) {
                    let slot = self.ensureSlot(videoId: neighbor.id, url: neighborURL, isPrimary: false)
                    slot.player.isMuted = true
                    slot.player.pause()
                }
            }
        }
    }

    func togglePlayPause() {
        guard let activeVideoId, let slot = slots[activeVideoId] else { return }
        if isPlaying && !isUserPaused {
            pauseByUser()
        } else {
            isUserPaused = false
            AudioSessionCoordinator.shared.ensureActive()
            slot.player.isMuted = isMuted
            slot.player.volume = 1.0
            playActiveSlot(slot)
        }
    }

    func pauseByUser() {
        guard let activeVideoId, let slot = slots[activeVideoId] else { return }
        isUserPaused = true
        isSpeedBoostActive = false
        slot.player.pause()
        isPlaying = false
        if currentTime > 1.0 {
            onProgressReport?(activeVideoId, currentTime)
        }
    }

    func resumeCurrent() {
        guard let activeVideoId, let slot = slots[activeVideoId], isFeedVisible, !isUserPaused else { return }
        AudioSessionCoordinator.shared.ensureActive()
        slot.player.isMuted = isMuted
        slot.player.volume = 1.0
        playActiveSlot(slot)
    }

    func setFeedVisible(_ visible: Bool) {
        guard isFeedVisible != visible else { return }
        isFeedVisible = visible
        guard let activeVideoId, let slot = slots[activeVideoId] else { return }
        if visible {
            if !isUserPaused {
                AudioSessionCoordinator.shared.ensureActive()
                slot.player.isMuted = isMuted
                slot.player.volume = 1.0
                playActiveSlot(slot)
            }
        } else {
            isSpeedBoostActive = false
            slot.player.pause()
            isPlaying = false
            if currentTime > 1.0 {
                onProgressReport?(activeVideoId, currentTime)
            }
        }
    }

    func setSpeedBoost(_ boosting: Bool) {
        guard isSpeedBoostActive != boosting else { return }
        isSpeedBoostActive = boosting
        applyEffectiveRateIfPlaying()
    }

    /// Pauses playback cleanly at scrub start so serial keyframe previews render smoothly without fighting playback.
    func beginScrubbing() {
        guard !isScrubbing else { return }
        wasPlayingBeforeScrub = isFeedVisible && !isUserPaused
        isScrubbing = true
        isBuffering = false
        chasePreviewTarget = nil
        lastDispatchedScrubTarget = -1
        isPreviewSeekInFlight = false
        scrubGeneration += 1
        if let activeVideoId, let slot = slots[activeVideoId] {
            slot.player.pause()
        }
    }

    /// Serial keyframe-snapped chasing seek: never cancels an in-flight preview decode blindly,
    /// guaranteeing live intermediate video frames update smoothly under the user's finger.
    func previewScrub(to targetSeconds: Double) {
        guard let activeVideoId, let slot = slots[activeVideoId] else { return }
        let clamped = clampSeekTarget(targetSeconds, for: slot)
        currentTime = clamped
        chasePreviewTarget = clamped
        if !isPreviewSeekInFlight {
            dispatchNextPreviewSeek(for: slot, videoId: activeVideoId, generation: scrubGeneration)
        }
    }

    func endScrubbing(commitTarget targetSeconds: Double? = nil) {
        let shouldResume = wasPlayingBeforeScrub
        wasPlayingBeforeScrub = false
        if let targetSeconds {
            seek(to: targetSeconds, resumePlayback: shouldResume)
            return
        }
        isScrubbing = false
        chasePreviewTarget = nil
        isPreviewSeekInFlight = false
        scrubGeneration += 1
        if shouldResume, isFeedVisible, !isUserPaused,
           let activeVideoId, let slot = slots[activeVideoId] {
            playActiveSlot(slot)
        }
    }

    func seek(to targetSeconds: Double, resumePlayback: Bool? = nil) {
        guard let activeVideoId, let slot = slots[activeVideoId] else { return }
        isScrubbing = false
        wasPlayingBeforeScrub = false
        chasePreviewTarget = nil
        isPreviewSeekInFlight = false
        scrubGeneration += 1

        let clamped = clampSeekTarget(targetSeconds, for: slot)
        currentTime = clamped
        isBuffering = true
        slot.player.currentItem?.cancelPendingSeeks()
        let cmTarget = CMTime(seconds: clamped, preferredTimescale: 600)
        let settleTolerance = CMTime(seconds: 0.08, preferredTimescale: 600)
        slot.player.seek(to: cmTarget, toleranceBefore: settleTolerance, toleranceAfter: settleTolerance) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor in
                guard let self,
                      self.activeVideoId == activeVideoId,
                      let currentSlot = self.slots[activeVideoId] else { return }
                self.isBuffering = false
                let shouldPlay = resumePlayback ?? (self.isFeedVisible && !self.isUserPaused)
                if shouldPlay && self.isFeedVisible && !self.isUserPaused {
                    self.playActiveSlot(currentSlot)
                }
                self.onProgressReport?(activeVideoId, clamped)
            }
        }
    }

    private func clampSeekTarget(_ targetSeconds: Double, for slot: Slot) -> Double {
        let maxDur = duration > 0 ? duration : (slot.player.currentItem?.duration.seconds ?? 0)
        if maxDur.isFinite && maxDur > 0.5 {
            return min(max(0, targetSeconds), max(0, maxDur - 0.3))
        }
        return max(0, targetSeconds)
    }

    private func dispatchNextPreviewSeek(for slot: Slot, videoId: Int, generation: Int) {
        guard let target = chasePreviewTarget,
              activeVideoId == videoId,
              generation == scrubGeneration else {
            isPreviewSeekInFlight = false
            return
        }
        lastDispatchedScrubTarget = target
        isPreviewSeekInFlight = true
        let cmTarget = CMTime(seconds: target, preferredTimescale: 600)
        slot.player.seek(
            to: cmTarget,
            toleranceBefore: .positiveInfinity,
            toleranceAfter: .positiveInfinity
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.activeVideoId == videoId,
                      self.scrubGeneration == generation,
                      let currentSlot = self.slots[videoId] else {
                    self?.isPreviewSeekInFlight = false
                    return
                }
                if let latest = self.chasePreviewTarget,
                   abs(latest - self.lastDispatchedScrubTarget) > 0.08 {
                    self.dispatchNextPreviewSeek(for: currentSlot, videoId: videoId, generation: generation)
                } else {
                    self.isPreviewSeekInFlight = false
                }
            }
        }
    }

    func seekByRatio(_ ratioDelta: Double) {
        guard duration > 0 else { return }
        let rawDelta = duration * ratioDelta
        let minStep = min(3.0, duration * 0.25)
        let delta = abs(rawDelta) < minStep ? (ratioDelta >= 0 ? minStep : -minStep) : rawDelta
        seek(to: currentTime + delta)
    }

    func tearDownAll() {
        neighborPrewarmTask?.cancel()
        neighborPrewarmTask = nil
        for slot in slots.values {
            slot.tearDown()
        }
        slots.removeAll()
        videoCacheProgress.removeAll()
        activeVideoId = nil
        isPlaying = false
        isBuffering = false
        isScrubbing = false
        wasPlayingBeforeScrub = false
        chasePreviewTarget = nil
        isPreviewSeekInFlight = false
        tempCacheProgress = 0
        bufferedRatio = 0
    }

    // MARK: - Private Helpers

    private func ensureSlot(videoId: Int, url: URL, isPrimary: Bool) -> Slot {
        if let existing = slots[videoId], existing.url == url, existing.player.currentItem != nil {
            existing.player.currentItem?.preferredForwardBufferDuration = isPrimary ? 30.0 : 2.5
            existing.cacheSession?.setFullDownloadEnabled(isPrimary)
            if let prog = existing.cacheSession?.latestProgress {
                videoCacheProgress[videoId] = max(videoCacheProgress[videoId] ?? 0, prog)
            }
            return existing
        }
        slots[videoId]?.tearDown()

        let prepared = StreamingTempVideoCache.shared.prepareAsset(
            for: url,
            fullDownloadEnabled: isPrimary
        ) { [weak self] ratio in
            guard let self else { return }
            self.videoCacheProgress[videoId] = ratio
            if self.activeVideoId == videoId {
                self.tempCacheProgress = ratio
                self.bufferedRatio = max(self.bufferedRatio, ratio)
            }
        }

        let item = AVPlayerItem(asset: prepared.asset)
        item.preferredForwardBufferDuration = isPrimary ? 30.0 : 2.5

        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .none
        player.isMuted = isPrimary ? isMuted : true
        player.volume = 1.0

        let slot = Slot(videoId: videoId, url: url, player: player, cacheSession: prepared.session)
        slots[videoId] = slot
        return slot
    }

    private func evictSlots(outside keepIds: Set<Int>) {
        let staleIds = slots.keys.filter { !keepIds.contains($0) }
        for id in staleIds {
            slots[id]?.tearDown()
            slots.removeValue(forKey: id)
        }
    }

    private func playActiveSlot(_ slot: Slot) {
        slot.player.isMuted = isMuted
        slot.player.volume = 1.0
        slot.player.playImmediately(atRate: effectiveRate)
        isPlaying = true
    }

    private func applyEffectiveRateIfPlaying() {
        guard let activeVideoId,
              let slot = slots[activeVideoId],
              isFeedVisible,
              !isUserPaused else { return }
        slot.player.rate = effectiveRate
    }

    private func attachActiveObservers(to slot: Slot, fallbackDuration: Double) {
        let videoId = slot.videoId

        slot.timeControlObservation = slot.player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.activeVideoId == videoId else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                    self.isBuffering = false
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = !self.isUserPaused && !self.isScrubbing
                case .paused:
                    self.isPlaying = false
                    if self.isUserPaused || self.isScrubbing {
                        self.isBuffering = false
                    }
                @unknown default:
                    break
                }
            }
        }

        if let item = slot.player.currentItem {
            slot.statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
                Task { @MainActor in
                    guard let self, self.activeVideoId == videoId else { return }
                    if observedItem.status == .readyToPlay {
                        let d = observedItem.duration.seconds
                        if d.isFinite && d > 0 {
                            self.duration = d
                        } else if fallbackDuration > 0 {
                            self.duration = fallbackDuration
                        }
                    } else if observedItem.status == .failed {
                        self.isBuffering = false
                    }
                }
            }

            slot.endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.activeVideoId == videoId, let currentSlot = self.slots[videoId] else { return }
                    currentSlot.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                    if self.isFeedVisible && !self.isUserPaused {
                        self.playActiveSlot(currentSlot)
                    }
                }
            }
        }

        let interval = CMTime(seconds: 0.15, preferredTimescale: 600)
        slot.timeObserverToken = slot.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.activeVideoId == videoId, let currentSlot = self.slots[videoId] else { return }
                let secs = time.seconds
                if !self.isScrubbing, secs.isFinite && secs >= 0 {
                    self.currentTime = secs
                    let wholeSec = Int(secs)
                    if wholeSec > 0 && wholeSec % 8 == 0 && wholeSec != self.lastReportedSecond {
                        self.lastReportedSecond = wholeSec
                        self.onProgressReport?(videoId, secs)
                    }
                }
                if let item = currentSlot.player.currentItem {
                    let itemDur = item.duration.seconds
                    if itemDur.isFinite && itemDur > 0 {
                        self.duration = itemDur
                    }
                    let diskRatio = self.videoCacheProgress[videoId] ?? self.tempCacheProgress
                    var timeRatio: Double = 0
                    if self.duration > 0 {
                        let ref = self.currentTime
                        let matchingRange = item.loadedTimeRanges
                            .map(\.timeRangeValue)
                            .first { CMTimeGetSeconds($0.start) <= ref + 0.5 && CMTimeGetSeconds($0.start) + CMTimeGetSeconds($0.duration) >= ref }
                            ?? item.loadedTimeRanges.last?.timeRangeValue
                        if let range = matchingRange {
                            let bufferedEnd = CMTimeGetSeconds(range.start) + CMTimeGetSeconds(range.duration)
                            if bufferedEnd.isFinite {
                                timeRatio = min(1.0, max(0.0, bufferedEnd / self.duration))
                            }
                        }
                    }
                    self.bufferedRatio = max(timeRatio, diskRatio)
                }
            }
        }
    }
}
