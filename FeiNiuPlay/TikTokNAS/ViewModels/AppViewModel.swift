import Combine
import Foundation
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case feed
    case library
    case stats
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: return "视界"
        case .library: return "典藏"
        case .stats: return "统计"
        case .settings: return "飞牛"
        }
    }

    var icon: String {
        switch self {
        case .feed: return "play.square.stack.fill"
        case .library: return "heart.text.square.fill"
        case .stats: return "chart.bar.xaxis"
        case .settings: return "server.rack"
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @AppStorage("nas_base_url") var baseURL: String = NASDefaults.defaultBaseURL
    @AppStorage("video_aspect_mode") var aspectModeRaw: String = VideoAspectMode.smart.rawValue
    @AppStorage("auto_resume_history") var autoResumeHistory: Bool = true
    @AppStorage("default_shuffle_feed") var defaultShuffleFeed: Bool = true
    @AppStorage("github_update_repo") var githubUpdateRepo: String = "wnxdzh/NASPlay-iOS"
    @AppStorage("github_update_token") var githubUpdateToken: String = ""

    @Published var selectedTab: MainTab = .feed
    @Published var isFeedOverlayVisible: Bool = false
    @Published private(set) var allVideos: [VideoItem] = []
    @Published private(set) var displayedVideos: [VideoItem] = []
    @Published private(set) var favoriteIDs: Set<Int> = []
    @Published private(set) var historyByVideoID: [Int: PlayHistoryItem] = [:]
    @Published private(set) var recentHistory: [PlayHistoryItem] = []

    @Published var sortMode: FeedSortMode = .shuffle {
        didSet { rebuildDisplayedVideos(preserveActive: false) }
    }
    @Published var selectedFolder: String = "全部" {
        didSet { rebuildDisplayedVideos(preserveActive: false) }
    }
    @Published var searchQuery: String = "" {
        didSet { rebuildDisplayedVideos(preserveActive: false) }
    }

    @Published var activeVideoID: Int?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var connectionLatencyMs: Int?
    @Published var toastMessage: String?
    @Published private(set) var serverProfiles: [VideoServerProfile] = []
    @Published private(set) var activeProfileID: String = ""

    let api: NASAPIClient
    let playerPool: VideoPlayerPool

    private var shuffledOrderIDs: [Int] = []
    private var toastTask: Task<Void, Never>?
    private var overlayAutoHideTask: Task<Void, Never>?

    var aspectMode: VideoAspectMode {
        get { VideoAspectMode(rawValue: aspectModeRaw) ?? .smart }
        set {
            aspectModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var availableFolders: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for v in allVideos {
            counts[v.folderName, default: 0] += 1
        }
        let sorted = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }.map { (name: $0.key, count: $0.value) }
        return [("全部", allVideos.count)] + sorted
    }

    var favoriteVideosList: [VideoItem] {
        allVideos.filter { favoriteIDs.contains($0.id) }
    }

    var historyVideosList: [(video: VideoItem, history: PlayHistoryItem)] {
        let map = Dictionary(uniqueKeysWithValues: allVideos.map { ($0.id, $0) })
        return recentHistory.compactMap { item in
            guard let video = map[item.videoId] else { return nil }
            return (video, item)
        }
    }

    init(api: NASAPIClient = NASAPIClient(), playerPool: VideoPlayerPool? = nil) {
        self.api = api
        let pool = playerPool ?? VideoPlayerPool()
        self.playerPool = pool
        self.sortMode = defaultShuffleFeed ? .shuffle : .latest

        let loaded = VideoServerProfileStore.load(
            profilesKey: "nas_profiles_v1",
            activeIDKey: "nas_active_profile_v1",
            legacyBaseURL: baseURL,
            defaultName: "默认 NAS 片库",
            normalize: NASFormatters.normalizeBaseURL
        )
        self.serverProfiles = loaded.profiles
        self.activeProfileID = loaded.activeID
        if let active = loaded.profiles.first(where: { $0.id == loaded.activeID }) {
            self.baseURL = active.baseURL
        }

        pool.onProgressReport = { [weak self] videoId, seconds in
            guard let self else { return }
            let serverURL = self.baseURL
            Task {
                await self.api.saveProgress(baseURL: serverURL, videoId: videoId, progressSeconds: seconds)
            }
        }
    }

    func toggleFeedOverlay() {
        setFeedOverlayVisible(!isFeedOverlayVisible, autoHide: !isFeedOverlayVisible && !playerPool.isUserPaused)
    }

    func setFeedOverlayVisible(_ visible: Bool, autoHide: Bool = true) {
        overlayAutoHideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.22)) {
            isFeedOverlayVisible = visible
        }
        if visible && autoHide && !playerPool.isUserPaused {
            scheduleOverlayAutoHide()
        }
    }

    func scheduleOverlayAutoHide() {
        overlayAutoHideTask?.cancel()
        overlayAutoHideTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled,
                  selectedTab == .feed,
                  !playerPool.isUserPaused else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                isFeedOverlayVisible = false
            }
        }
    }

    func initialLoadIfNeeded() async {
        guard allVideos.isEmpty && !isLoading else { return }
        await reloadLibrary(reshuffle: defaultShuffleFeed)
    }

    func reloadLibrary(reshuffle: Bool = false) async {
        isLoading = true
        errorMessage = nil
        let start = ContinuousClock.now
        let currentServer = NASFormatters.normalizeBaseURL(baseURL)

        do {
            async let videosTask = api.fetchVideos(baseURL: currentServer)
            async let favTask = api.fetchFavoriteIDs(baseURL: currentServer)
            async let historyTask = try? api.fetchHistory(baseURL: currentServer)

            let (videos, favIds, historyList) = try await (videosTask, favTask, historyTask)
            let elapsed = start.duration(to: ContinuousClock.now)
            connectionLatencyMs = max(1, Int(Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15))

            allVideos = videos
            favoriteIDs = Set(favIds)
            if let historyList {
                applyHistory(historyList)
            }

            if reshuffle || shuffledOrderIDs.isEmpty {
                shuffledOrderIDs = videos.map(\.id).shuffled()
            } else {
                let existing = Set(shuffledOrderIDs)
                let added = videos.map(\.id).filter { !existing.contains($0) }.shuffled()
                shuffledOrderIDs.append(contentsOf: added)
            }

            rebuildDisplayedVideos(preserveActive: !reshuffle)
            isLoading = false
        } catch {
            isLoading = false
            connectionLatencyMs = nil
            errorMessage = "无法连接飞牛 NAS（\(currentServer)）\n\(error.localizedDescription)"
        }
    }

    func refreshHistoryAndFavorites() async {
        let currentServer = NASFormatters.normalizeBaseURL(baseURL)
        async let favTask = api.fetchFavoriteIDs(baseURL: currentServer)
        async let historyTask = try? api.fetchHistory(baseURL: currentServer)
        let (favIds, historyList) = await (favTask, historyTask)
        favoriteIDs = Set(favIds)
        if let historyList {
            applyHistory(historyList)
        }
    }

    func reshuffleFeed() {
        shuffledOrderIDs = allVideos.map(\.id).shuffled()
        if sortMode != .shuffle {
            sortMode = .shuffle
        } else {
            rebuildDisplayedVideos(preserveActive: false)
        }
        showToast("已随机刷新推荐序列")
    }

    func handleActiveVideoChanged(_ newID: Int?) {
        guard let newID,
              let idx = displayedVideos.firstIndex(where: { $0.id == newID }) else {
            return
        }
        setFeedOverlayVisible(false, autoHide: false)
        let video = displayedVideos[idx]
        var neighbors: [VideoItem] = []
        if idx + 1 < displayedVideos.count {
            neighbors.append(displayedVideos[idx + 1])
        }
        if idx - 1 >= 0 {
            neighbors.append(displayedVideos[idx - 1])
        }
        let savedProgress: Double? = autoResumeHistory
            ? historyByVideoID[video.id].map { Double($0.progress) }
            : nil
        playerPool.activate(
            video: video,
            neighbors: neighbors,
            baseURL: baseURL,
            resumeTime: savedProgress
        )
    }

    func jumpToVideoInFeed(_ video: VideoItem, onlyFavorites: Bool = false) {
        if onlyFavorites {
            selectedFolder = "全部"
            searchQuery = ""
            sortMode = .favorites
        } else if !displayedVideos.contains(where: { $0.id == video.id }) {
            selectedFolder = "全部"
            searchQuery = ""
            if sortMode == .favorites {
                sortMode = .latest
            }
        }
        rebuildDisplayedVideos(preserveActive: true)
        selectedTab = .feed
        playerPool.setFeedVisible(true)
        activeVideoID = video.id
        handleActiveVideoChanged(video.id)
    }

    func isFavorited(_ videoId: Int) -> Bool {
        favoriteIDs.contains(videoId)
    }

    func toggleFavorite(for video: VideoItem, forceFavoriteOnly: Bool = false) async {
        if forceFavoriteOnly && favoriteIDs.contains(video.id) {
            return
        }
        let wasFav = favoriteIDs.contains(video.id)
        if wasFav {
            favoriteIDs.remove(video.id)
        } else {
            favoriteIDs.insert(video.id)
        }

        do {
            let serverState = try await api.toggleFavorite(baseURL: baseURL, videoId: video.id)
            if serverState {
                favoriteIDs.insert(video.id)
            } else {
                favoriteIDs.remove(video.id)
                if sortMode == .favorites {
                    rebuildDisplayedVideos(preserveActive: true)
                }
            }
        } catch {
            if wasFav {
                favoriteIDs.insert(video.id)
            } else {
                favoriteIDs.remove(video.id)
            }
            showToast("收藏同步失败，请检查网络连接")
        }
    }

    func deleteVideoFromNAS(_ video: VideoItem) async -> Bool {
        do {
            let ok = try await api.deleteVideo(baseURL: baseURL, videoId: video.id)
            guard ok else {
                showToast("删除未成功")
                return false
            }
            let deletedWasActive = (activeVideoID == video.id)
            var nextVideoID: Int?
            if deletedWasActive, let currentIdx = displayedVideos.firstIndex(where: { $0.id == video.id }) {
                if currentIdx + 1 < displayedVideos.count {
                    nextVideoID = displayedVideos[currentIdx + 1].id
                } else if currentIdx - 1 >= 0 {
                    nextVideoID = displayedVideos[currentIdx - 1].id
                }
            }
            allVideos.removeAll { $0.id == video.id }
            favoriteIDs.remove(video.id)
            shuffledOrderIDs.removeAll { $0 == video.id }
            if deletedWasActive {
                activeVideoID = nextVideoID
            }
            rebuildDisplayedVideos(preserveActive: true)
            showToast("已从 NAS 删除该视频")
            return true
        } catch {
            showToast("删除失败：\(error.localizedDescription)")
            return false
        }
    }

    func cycleAspectMode() {
        let all = VideoAspectMode.allCases
        let currentIdx = all.firstIndex(of: aspectMode) ?? 0
        let next = all[(currentIdx + 1) % all.count]
        aspectMode = next
        showToast("画面比例：\(next.title)")
    }

    func selectServerProfile(_ profile: VideoServerProfile) async {
        activeProfileID = profile.id
        VideoServerProfileStore.save(
            profiles: serverProfiles,
            activeID: activeProfileID,
            profilesKey: "nas_profiles_v1",
            activeIDKey: "nas_active_profile_v1"
        )
        await updateServerURL(profile.baseURL)
    }

    func upsertServerProfile(_ profile: VideoServerProfile) async {
        let normalized = VideoServerProfile(
            id: profile.id,
            name: profile.name,
            baseURL: NASFormatters.normalizeBaseURL(profile.baseURL)
        )
        if let idx = serverProfiles.firstIndex(where: { $0.id == normalized.id }) {
            serverProfiles[idx] = normalized
        } else {
            serverProfiles.append(normalized)
        }
        activeProfileID = normalized.id
        VideoServerProfileStore.save(
            profiles: serverProfiles,
            activeID: activeProfileID,
            profilesKey: "nas_profiles_v1",
            activeIDKey: "nas_active_profile_v1"
        )
        await updateServerURL(normalized.baseURL)
    }

    func deleteServerProfile(_ profile: VideoServerProfile) async {
        guard serverProfiles.count > 1 else { return }
        serverProfiles.removeAll { $0.id == profile.id }
        if activeProfileID == profile.id, let first = serverProfiles.first {
            activeProfileID = first.id
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "nas_profiles_v1",
                activeIDKey: "nas_active_profile_v1"
            )
            await updateServerURL(first.baseURL)
        } else {
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "nas_profiles_v1",
                activeIDKey: "nas_active_profile_v1"
            )
        }
    }

    func updateServerURL(_ newURL: String) async {
        let norm = NASFormatters.normalizeBaseURL(newURL)
        baseURL = norm
        if let idx = serverProfiles.firstIndex(where: { $0.id == activeProfileID }) {
            serverProfiles[idx].baseURL = norm
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "nas_profiles_v1",
                activeIDKey: "nas_active_profile_v1"
            )
        }
        playerPool.tearDownAll()
        allVideos = []
        displayedVideos = []
        activeVideoID = nil
        await reloadLibrary(reshuffle: defaultShuffleFeed)
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                toastMessage = nil
            }
        }
    }

    // MARK: - Private

    private func applyHistory(_ items: [PlayHistoryItem]) {
        recentHistory = items
        var map: [Int: PlayHistoryItem] = [:]
        for item in items where map[item.videoId] == nil {
            map[item.videoId] = item
        }
        historyByVideoID = map
    }

    private func rebuildDisplayedVideos(preserveActive: Bool) {
        let previousActive = activeVideoID
        var filtered = allVideos

        if sortMode == .favorites {
            filtered = filtered.filter { favoriteIDs.contains($0.id) }
        }

        if selectedFolder != "全部" {
            filtered = filtered.filter { $0.folderName == selectedFolder }
        }

        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            filtered = filtered.filter {
                $0.title.localizedCaseInsensitiveContains(trimmedSearch) ||
                $0.folderName.localizedCaseInsensitiveContains(trimmedSearch)
            }
        }

        switch sortMode {
        case .shuffle:
            let rank = Dictionary(uniqueKeysWithValues: shuffledOrderIDs.enumerated().map { ($1, $0) })
            filtered.sort { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
        case .latest, .favorites:
            break
        }

        displayedVideos = filtered

        if filtered.isEmpty {
            activeVideoID = nil
            playerPool.tearDownAll()
            return
        }

        if preserveActive, let previousActive, filtered.contains(where: { $0.id == previousActive }) {
            activeVideoID = previousActive
            handleActiveVideoChanged(previousActive)
        } else {
            let firstID = filtered[0].id
            activeVideoID = firstID
            handleActiveVideoChanged(firstID)
        }
    }
}
