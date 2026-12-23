import Combine
import Foundation
import SwiftUI

enum TriPickMainTab: String, CaseIterable, Identifiable {
    case explore
    case cached
    case library
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .explore: return "发现"
        case .cached: return "NAS缓存"
        case .library: return "典藏"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .explore: return "sparkles.tv.fill"
        case .cached: return "internaldrive.fill"
        case .library: return "heart.text.square.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

enum HeroPlaylistSource: Equatable {
    case explore
    case cached
    case favorites
    case fixed
}

struct HeroPresentationSession: Identifiable, Equatable {
    let id: String
    let heroSourceID: String
    let initialItem: TriPickItem
    let playlistSource: HeroPlaylistSource
    let playlist: [TriPickItem]
}

@MainActor
final class TriPickViewModel: ObservableObject {
    @AppStorage("tripick_base_url") var baseURL: String = TriPickDefaults.defaultBaseURL
    @AppStorage("tripick_aspect_mode") var aspectModeRaw: String = TriPickAspectMode.fit.rawValue
    @AppStorage("tripick_github_repo") var githubUpdateRepo: String = "wnxdzh/NASPlay-iOS"
    @AppStorage("tripick_github_token") var githubUpdateToken: String = ""

    @Published var selectedTab: TriPickMainTab = .explore {
        didSet {
            if oldValue != selectedTab {
                resetChromeVisibility()
            }
        }
    }
    @Published var isChromeVisible: Bool = true
    @Published var exploreTab: ExploreFeedTab = .pektino {
        didSet {
            if oldValue != exploreTab {
                resetChromeVisibility()
                Task { await reloadExplore() }
            }
        }
    }
    @Published var allSourceFilter: TriPickSource? = nil

    // Filters per source
    @Published var pektinoTab: String = "daily"
    @Published var pektinoSort: String = "favorite"
    @Published var twiclipBoard: String = "heat"
    @Published var twiclipSort: String = "rank"
    @Published var gofileTab: String = "hot"
    @Published var linkexSort: String = "popular_24h"
    @Published var searchQuery: String = ""

    @Published private(set) var items: [TriPickItem] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasMore: Bool = true
    @Published private(set) var errorMessage: String?

    @Published private(set) var cacheItems: [CachedVideoEntry] = []
    @Published private(set) var cacheDirPath: String = "/data/cache"
    @Published private(set) var isLoadingCache: Bool = false

    @Published private(set) var favorites: [TriPickItem] = []
    @Published private(set) var history: [TriPickItem] = []
    @Published private(set) var cacheTaskStates: [String: CacheTaskState] = [:]

    @Published private(set) var healthInfo: TriPickHealthResponse?
    @Published private(set) var latencyMs: Int?
    @Published var presentedSession: HeroPresentationSession?
    @Published var toastMessage: String?
    @Published private(set) var serverProfiles: [VideoServerProfile] = []
    @Published private(set) var activeProfileID: String = ""

    let api: TriPickAPIClient
    let playerPool: TriPickPlayerPool

    // Pagination state
    private var pektinoPage = 1
    private var twiclipOffset = 0
    private var gofileOffset = 0
    private var linkexCursor: String?
    private var seenKeys: Set<String> = []
    private var requestToken = UUID()
    private var pollingTasks: [String: Task<Void, Never>] = [:]
    private var toastTask: Task<Void, Never>?
    private var scrollAccumulator: CGFloat = 0

    private static let favStorageKey = "tripick_ios_favs_v1"
    private static let histStorageKey = "tripick_ios_hist_v1"

    var aspectMode: TriPickAspectMode {
        get { TriPickAspectMode(rawValue: aspectModeRaw) ?? .fit }
        set {
            aspectModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var visibleExploreItems: [TriPickItem] {
        if exploreTab == .all, let filter = allSourceFilter {
            return items.filter { $0.source == filter.rawValue }
        }
        return items
    }

    var totalCachedBytes: Int64 {
        cacheItems.reduce(0) { $0 + $1.size }
    }

    init(api: TriPickAPIClient = TriPickAPIClient(), playerPool: TriPickPlayerPool? = nil) {
        self.api = api
        self.playerPool = playerPool ?? TriPickPlayerPool()
        loadPersistedLibrary()

        let loaded = VideoServerProfileStore.load(
            profilesKey: "tripick_profiles_v1",
            activeIDKey: "tripick_active_profile_v1",
            legacyBaseURL: baseURL,
            defaultName: "默认 TriPick",
            normalize: TriPickFormatters.normalizeBaseURL
        )
        self.serverProfiles = loaded.profiles
        self.activeProfileID = loaded.activeID
        if let active = loaded.profiles.first(where: { $0.id == loaded.activeID }) {
            self.baseURL = active.baseURL
        }
    }

    func resetChromeVisibility() {
        scrollAccumulator = 0
        if !isChromeVisible {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                isChromeVisible = true
            }
        }
    }

    func handleScrollChange(
        oldOffset: CGFloat,
        newOffset: CGFloat,
        contentHeight: CGFloat,
        containerHeight: CGFloat
    ) {
        if newOffset <= 24 {
            scrollAccumulator = 0
            if !isChromeVisible {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    isChromeVisible = true
                }
            }
            return
        }

        // Ignore bottom rubber-band bounce so bouncing back doesn't falsely toggle bars
        if contentHeight > containerHeight, newOffset > (contentHeight - containerHeight + 8) {
            return
        }

        let delta = newOffset - oldOffset
        if abs(delta) < 0.5 || abs(delta) > 280 {
            return
        }

        if (delta > 0 && scrollAccumulator < 0) || (delta < 0 && scrollAccumulator > 0) {
            scrollAccumulator = 0
        }
        scrollAccumulator += delta

        if scrollAccumulator > 22 {
            scrollAccumulator = 0
            if isChromeVisible {
                withAnimation(.easeInOut(duration: 0.22)) {
                    isChromeVisible = false
                }
            }
        } else if scrollAccumulator < -18 {
            scrollAccumulator = 0
            if !isChromeVisible {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    isChromeVisible = true
                }
            }
        }
    }

    func initialLoadIfNeeded() async {
        if items.isEmpty && !isLoading {
            await reloadExplore()
        }
        await refreshHealth()
    }

    func refreshHealth() async {
        if let res = try? await api.fetchHealth(baseURL: baseURL) {
            healthInfo = res.health
            latencyMs = res.latencyMs
        }
    }

    func reloadExplore() async {
        requestToken = UUID()
        let currentToken = requestToken
        isLoading = true
        errorMessage = nil
        hasMore = true
        items = []
        pektinoPage = 1
        twiclipOffset = 0
        gofileOffset = 0
        linkexCursor = nil
        seenKeys = []

        await loadMoreExplore(token: currentToken)
    }

    func loadMoreExploreIfNeeded(currentItem: TriPickItem) async {
        guard !isLoading, hasMore else { return }
        let list = visibleExploreItems
        if let idx = list.firstIndex(where: { $0.id == currentItem.id }),
           idx >= max(0, list.count - 6) {
            await loadMoreExplore(token: requestToken)
        }
    }

    func loadMoreExplore() async {
        guard !isLoading, hasMore else { return }
        await loadMoreExplore(token: requestToken)
    }

    private func loadMoreExplore(token: UUID) async {
        isLoading = true
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let server = TriPickFormatters.normalizeBaseURL(baseURL)

        do {
            let fetched: [TriPickItem]
            var moreAvailable = false

            switch exploreTab {
            case .pektino:
                let resp = try await api.fetchPektino(baseURL: server, tab: pektinoTab, sort: pektinoSort, page: pektinoPage, query: q)
                pektinoPage += 1
                moreAvailable = resp.hasMore ?? !resp.items.isEmpty
                fetched = resp.items
            case .twiclip:
                let resp = try await api.fetchTwiclip(baseURL: server, board: twiclipBoard, sort: twiclipSort, offset: twiclipOffset, query: q)
                twiclipOffset += resp.items.count
                let total = resp.total ?? 0
                moreAvailable = !resp.items.isEmpty && twiclipOffset < total
                fetched = resp.items
            case .gofile:
                let resp = try await api.fetchGofile(baseURL: server, tab: gofileTab, offset: gofileOffset, limit: 30, query: q)
                gofileOffset += resp.items.count
                let total = resp.total ?? 0
                moreAvailable = !resp.items.isEmpty && gofileOffset < total
                fetched = resp.items
            case .linkex:
                let resp = try await api.fetchLinkex(baseURL: server, sort: linkexSort, cursor: linkexCursor, query: q)
                linkexCursor = resp.nextCursor
                moreAvailable = (resp.hasMore ?? false) && resp.nextCursor != nil
                fetched = resp.items
            case .all:
                async let pk = try? api.fetchPektino(baseURL: server, tab: "daily", sort: "favorite", page: pektinoPage, query: q)
                async let tw = try? api.fetchTwiclip(baseURL: server, board: "heat", sort: "rank", offset: twiclipOffset, query: q)
                async let gf = try? api.fetchGofile(baseURL: server, tab: "hot", offset: gofileOffset, limit: 24, query: q)
                async let lx = try? api.fetchLinkex(baseURL: server, sort: "popular_24h", cursor: linkexCursor, query: q)

                let (rPk, rTw, rGf, rLx) = await (pk, tw, gf, lx)
                if let rPk { pektinoPage += 1; if rPk.hasMore == true { moreAvailable = true } }
                if let rTw { twiclipOffset += rTw.items.count; if twiclipOffset < (rTw.total ?? 0) { moreAvailable = true } }
                if let rGf { gofileOffset += rGf.items.count; if gofileOffset < (rGf.total ?? 0) { moreAvailable = true } }
                if let rLx { linkexCursor = rLx.nextCursor; if rLx.hasMore == true && rLx.nextCursor != nil { moreAvailable = true } }

                fetched = Self.interleave(
                    rPk?.items ?? [],
                    rTw?.items ?? [],
                    rGf?.items ?? [],
                    rLx?.items ?? []
                )
            }

            guard token == requestToken else { return }
            let unique = fetched.filter { seenKeys.insert($0.id).inserted }
            items.append(contentsOf: unique)
            hasMore = moreAvailable && !unique.isEmpty
            isLoading = false
        } catch {
            guard token == requestToken else { return }
            isLoading = false
            if items.isEmpty {
                errorMessage = "无法连接飞牛 TriPick 服务（\(server)）\n\(error.localizedDescription)"
            } else {
                showToast("加载失败：\(error.localizedDescription)")
            }
        }
    }

    static func interleave(_ arrays: [TriPickItem]...) -> [TriPickItem] {
        let maxCount = arrays.map(\.count).max() ?? 0
        var result: [TriPickItem] = []
        for idx in 0..<maxCount {
            for arr in arrays where idx < arr.count {
                result.append(arr[idx])
            }
        }
        return result
    }

    func loadCacheList() async {
        isLoadingCache = true
        defer { isLoadingCache = false }
        do {
            let res = try await api.fetchCacheList(baseURL: baseURL)
            cacheDirPath = res.dir
            cacheItems = res.items.filter(\.exists)
        } catch {
            showToast("读取 NAS 缓存列表失败")
        }
    }

    // MARK: - Hero Presentation

    func openExploreCard(_ item: TriPickItem, heroSourceID: String) {
        recordHistory(item)
        let playables = visibleExploreItems.filter(\.isVideoPlayable)
        presentedSession = HeroPresentationSession(
            id: "\(heroSourceID)-\(UUID().uuidString)",
            heroSourceID: heroSourceID,
            initialItem: item,
            playlistSource: item.isVideoPlayable ? .explore : .fixed,
            playlist: item.isVideoPlayable ? playables : [item]
        )
    }

    func openCard(
        _ item: TriPickItem,
        in list: [TriPickItem],
        heroSourceID: String,
        playlistSource: HeroPlaylistSource = .fixed
    ) {
        recordHistory(item)
        let playlist: [TriPickItem]
        if item.isVideoPlayable {
            let playables = list.filter(\.isVideoPlayable)
            playlist = playables.contains(where: { $0.id == item.id }) ? playables : [item]
        } else {
            playlist = [item]
        }
        presentedSession = HeroPresentationSession(
            id: "\(heroSourceID)-\(UUID().uuidString)",
            heroSourceID: heroSourceID,
            initialItem: item,
            playlistSource: item.isVideoPlayable ? playlistSource : .fixed,
            playlist: playlist
        )
    }

    // MARK: - Favorites & History

    func isFavorited(_ item: TriPickItem) -> Bool {
        favorites.contains { $0.id == item.id }
    }

    func toggleFavorite(_ item: TriPickItem) {
        if let idx = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: idx)
            showToast("已取消收藏")
        } else {
            var copy = item
            copy.savedAt = Date().timeIntervalSince1970
            favorites.insert(copy, at: 0)
            showToast("已加入典藏")
        }
        persistLibrary()
    }

    func recordHistory(_ item: TriPickItem) {
        history.removeAll { $0.id == item.id }
        var copy = item
        copy.viewedAt = Date().timeIntervalSince1970
        history.insert(copy, at: 0)
        if history.count > 60 {
            history = Array(history.prefix(60))
        }
        persistLibrary()
    }

    func clearHistory() {
        history = []
        persistLibrary()
        showToast("已清空浏览足迹")
    }

    // MARK: - NAS Cache Actions

    func cacheState(for item: TriPickItem) -> CacheTaskState {
        if item.cached { return .cached }
        return cacheTaskStates[item.id] ?? .idle
    }

    func triggerCacheToNAS(_ item: TriPickItem) async {
        guard item.source == "pektino" || item.source == "twiclip" else {
            showToast("该来源暂不支持直存 NAS")
            return
        }
        if item.cached || cacheState(for: item) == .cached {
            showToast("已缓存在飞牛 NAS 中")
            return
        }
        if case .downloading = cacheState(for: item) {
            showToast("正在缓存至飞牛 NAS…")
            return
        }

        do {
            let st = try await api.addCache(baseURL: baseURL, item: item)
            if st.state == "cached" {
                markItemCached(item.id)
                showToast("已秒存到飞牛 NAS")
            } else if st.state == "downloading" {
                cacheTaskStates[item.id] = .downloading(st.pct ?? 0)
                showToast("已开始缓存到飞牛 NAS")
                startPollingCache(for: item)
            } else {
                showToast("缓存请求未成功")
            }
        } catch {
            showToast("缓存失败：\(error.localizedDescription)")
        }
    }

    private func startPollingCache(for item: TriPickItem) {
        pollingTasks[item.id]?.cancel()
        pollingTasks[item.id] = Task {
            var noneCount = 0
            for _ in 0..<240 {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                guard let st = try? await api.fetchCacheStatus(baseURL: baseURL, item: item) else { continue }
                if st.state == "cached" {
                    markItemCached(item.id)
                    showToast("已缓存到 NAS：\(item.displayTitle)")
                    pollingTasks.removeValue(forKey: item.id)
                    return
                } else if st.state == "downloading" {
                    noneCount = 0
                    let pct = st.pct ?? (st.total.flatMap { tot in tot > 0 ? Int((st.done ?? 0) * 100 / tot) : 0 } ?? 0)
                    cacheTaskStates[item.id] = .downloading(min(99, max(0, pct)))
                } else {
                    noneCount += 1
                    if noneCount >= 3 {
                        cacheTaskStates[item.id] = .idle
                        showToast("缓存中断，请检查 NAS 网络后重试")
                        pollingTasks.removeValue(forKey: item.id)
                        return
                    }
                }
            }
        }
    }

    private func markItemCached(_ itemId: String) {
        cacheTaskStates[itemId] = .cached
        if let idx = items.firstIndex(where: { $0.id == itemId }) {
            items[idx].cached = true
        }
        if let idx = favorites.firstIndex(where: { $0.id == itemId }) {
            favorites[idx].cached = true
        }
        if let idx = history.firstIndex(where: { $0.id == itemId }) {
            history[idx].cached = true
        }
        persistLibrary()
    }

    func selectServerProfile(_ profile: VideoServerProfile) async {
        activeProfileID = profile.id
        VideoServerProfileStore.save(
            profiles: serverProfiles,
            activeID: activeProfileID,
            profilesKey: "tripick_profiles_v1",
            activeIDKey: "tripick_active_profile_v1"
        )
        await updateServerURL(profile.baseURL)
    }

    func upsertServerProfile(_ profile: VideoServerProfile) async {
        let normalized = VideoServerProfile(
            id: profile.id,
            name: profile.name,
            baseURL: TriPickFormatters.normalizeBaseURL(profile.baseURL)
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
            profilesKey: "tripick_profiles_v1",
            activeIDKey: "tripick_active_profile_v1"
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
                profilesKey: "tripick_profiles_v1",
                activeIDKey: "tripick_active_profile_v1"
            )
            await updateServerURL(first.baseURL)
        } else {
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "tripick_profiles_v1",
                activeIDKey: "tripick_active_profile_v1"
            )
        }
    }

    func updateServerURL(_ newURL: String) async {
        let norm = TriPickFormatters.normalizeBaseURL(newURL)
        baseURL = norm
        if let idx = serverProfiles.firstIndex(where: { $0.id == activeProfileID }) {
            serverProfiles[idx].baseURL = norm
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "tripick_profiles_v1",
                activeIDKey: "tripick_active_profile_v1"
            )
        }
        playerPool.tearDownAll()
        await refreshHealth()
        await reloadExplore()
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                toastMessage = nil
            }
        }
    }

    // MARK: - Persistence

    private func loadPersistedLibrary() {
        let decoder = JSONDecoder()
        if let data = UserDefaults.standard.data(forKey: Self.favStorageKey),
           let decoded = try? decoder.decode([TriPickItem].self, from: data) {
            favorites = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.histStorageKey),
           let decoded = try? decoder.decode([TriPickItem].self, from: data) {
            history = decoded
        }
    }

    private func persistLibrary() {
        let encoder = JSONEncoder()
        if let favData = try? encoder.encode(favorites) {
            UserDefaults.standard.set(favData, forKey: Self.favStorageKey)
        }
        if let histData = try? encoder.encode(history) {
            UserDefaults.standard.set(histData, forKey: Self.histStorageKey)
        }
    }
}
