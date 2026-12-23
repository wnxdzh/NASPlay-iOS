import SwiftUI

@MainActor
final class ReelDeckViewModel: ObservableObject {
    @AppStorage("reeldeck_base_url") var baseURL: String = ReelDeckDefaults.defaultBaseURL

    @Published private(set) var serverProfiles: [VideoServerProfile] = []
    @Published private(set) var activeProfileID: String = ""
    @Published private(set) var libraries: [ReelDeckLibrary] = []
    @Published private(set) var authors: [ReelDeckAuthor] = []
    @Published private(set) var sortedVideosByAuthor: [String: [ReelDeckVideo]] = [:]
    @Published private(set) var authorSortKeyMap: [String: Int64] = [:]
    @Published var selectedLibraryId: String? = nil
    @Published private(set) var favoriteIDs: Set<String> = []
    @Published private(set) var progressMap: [String: ReelDeckProgressItem] = [:]

    @Published private(set) var isLoading = false
    @Published private(set) var isRescanning = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?
    @Published var activeSession: ReelDeckPlayerSession?

    let api: ReelDeckAPIClient
    private var toastTask: Task<Void, Never>?

    init(api: ReelDeckAPIClient = ReelDeckAPIClient()) {
        self.api = api
        let loaded = VideoServerProfileStore.load(
            profilesKey: "reeldeck_profiles_v1",
            activeIDKey: "reeldeck_active_profile_v1",
            legacyBaseURL: baseURL,
            defaultName: "默认 ReelDeck",
            normalize: ReelDeckFormatters.normalizeBaseURL
        )
        self.serverProfiles = loaded.profiles
        self.activeProfileID = loaded.activeID
        if let active = loaded.profiles.first(where: { $0.id == loaded.activeID }) {
            self.baseURL = active.baseURL
        }
    }

    func selectServerProfile(_ profile: VideoServerProfile) async {
        activeProfileID = profile.id
        VideoServerProfileStore.save(
            profiles: serverProfiles,
            activeID: activeProfileID,
            profilesKey: "reeldeck_profiles_v1",
            activeIDKey: "reeldeck_active_profile_v1"
        )
        await updateServerURL(profile.baseURL)
    }

    func upsertServerProfile(_ profile: VideoServerProfile) async {
        let normalized = VideoServerProfile(
            id: profile.id,
            name: profile.name,
            baseURL: ReelDeckFormatters.normalizeBaseURL(profile.baseURL)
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
            profilesKey: "reeldeck_profiles_v1",
            activeIDKey: "reeldeck_active_profile_v1"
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
                profilesKey: "reeldeck_profiles_v1",
                activeIDKey: "reeldeck_active_profile_v1"
            )
            await updateServerURL(first.baseURL)
        } else {
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "reeldeck_profiles_v1",
                activeIDKey: "reeldeck_active_profile_v1"
            )
        }
    }

    var filteredAuthors: [ReelDeckAuthor] {
        let list: [ReelDeckAuthor]
        if let libId = selectedLibraryId {
            list = authors.filter { $0.libraryId == libId }
        } else {
            list = authors
        }
        return list.sorted { a, b in
            let ka = authorSortKeyMap[a.id] ?? 0
            let kb = authorSortKeyMap[b.id] ?? 0
            if ka != kb { return ka > kb }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    var favoriteVideos: [ReelDeckVideo] {
        var seen: Set<String> = []
        var collected: [ReelDeckVideo] = []
        for author in authors {
            for v in (author.flatVideos ?? []) where favoriteIDs.contains(v.id) {
                if seen.insert(v.id).inserted {
                    collected.append(v)
                }
            }
        }
        return Self.computeSortedVideos(collected)
    }

    func startPlayingFavorites(startingWith video: ReelDeckVideo) {
        let favs = favoriteVideos
        let savedTime = progressMap[video.id]?.time ?? 0
        let favAuthor = ReelDeckAuthor(
            id: "__favorites__",
            name: "我的收藏",
            libraryId: nil,
            libraryName: "收藏列表",
            coverUrl: video.posterUrl,
            videoCount: favs.count,
            latestDate: video.dateLabel,
            flatVideos: favs
        )
        activeSession = ReelDeckPlayerSession(
            author: favAuthor,
            videos: favs.isEmpty ? [video] : favs,
            initialVideoID: video.id,
            initialSeekSeconds: savedTime > 1.5 ? savedTime : 0
        )
    }

    func sortedVideos(for author: ReelDeckAuthor) -> [ReelDeckVideo] {
        if let cached = sortedVideosByAuthor[author.id] {
            return cached
        }
        return Self.computeSortedVideos(author.flatVideos ?? [])
    }

    nonisolated private static func computeSortedVideos(_ vids: [ReelDeckVideo]) -> [ReelDeckVideo] {
        let keyed: [(video: ReelDeckVideo, key: Int64, mtime: Double)] = vids.map {
            ($0, $0.effectiveSortKey, $0.mtimeMs ?? 0)
        }
        return keyed.sorted { a, b in
            if a.key != b.key { return a.key > b.key }
            return a.mtime > b.mtime
        }.map(\.video)
    }

    private func rebuildAuthorCaches(from list: [ReelDeckAuthor]) async {
        let computed = await Task.detached(priority: .userInitiated) { () -> ([String: [ReelDeckVideo]], [String: Int64]) in
            var videosMap: [String: [ReelDeckVideo]] = [:]
            var keyMap: [String: Int64] = [:]
            videosMap.reserveCapacity(list.count)
            keyMap.reserveCapacity(list.count)
            for author in list {
                let sorted = Self.computeSortedVideos(author.flatVideos ?? [])
                videosMap[author.id] = sorted
                keyMap[author.id] = sorted.first?.effectiveSortKey ?? 0
            }
            return (videosMap, keyMap)
        }.value
        self.sortedVideosByAuthor = computed.0
        self.authorSortKeyMap = computed.1
    }

    func latestProgress(for author: ReelDeckAuthor) -> (video: ReelDeckVideo, progress: ReelDeckProgressItem)? {
        let vids = sortedVideos(for: author)
        var best: (ReelDeckVideo, ReelDeckProgressItem)?
        for v in vids {
            if let p = progressMap[v.id], p.time > 0.5 {
                if let current = best {
                    if (p.updatedAt ?? 0) > (current.1.updatedAt ?? 0) {
                        best = (v, p)
                    }
                } else {
                    best = (v, p)
                }
            }
        }
        return best
    }

    func startPlayingAuthor(_ author: ReelDeckAuthor, resume: Bool) {
        let vids = sortedVideos(for: author)
        guard let first = vids.first else {
            showToast("该作者暂无可播放视频")
            return
        }
        if resume, let saved = latestProgress(for: author) {
            activeSession = ReelDeckPlayerSession(
                author: author,
                videos: vids,
                initialVideoID: saved.video.id,
                initialSeekSeconds: saved.progress.time
            )
        } else {
            activeSession = ReelDeckPlayerSession(
                author: author,
                videos: vids,
                initialVideoID: first.id,
                initialSeekSeconds: 0
            )
        }
    }

    func startPlayingVideo(_ video: ReelDeckVideo, in author: ReelDeckAuthor) {
        let vids = sortedVideos(for: author)
        let savedTime = progressMap[video.id]?.time ?? 0
        activeSession = ReelDeckPlayerSession(
            author: author,
            videos: vids,
            initialVideoID: video.id,
            initialSeekSeconds: savedTime > 1.5 ? savedTime : 0
        )
    }

    func initialLoadIfNeeded() async {
        guard authors.isEmpty && !isLoading else { return }
        await reloadLibrary()
    }

    func reloadLibrary() async {
        isLoading = true
        errorMessage = nil
        let server = ReelDeckFormatters.normalizeBaseURL(baseURL)
        do {
            async let libTask = api.fetchLibrary(baseURL: server)
            async let favTask = try? api.fetchFavorites(baseURL: server)
            async let progTask = try? api.fetchProgress(baseURL: server)

            let (libResp, favs, progs) = try await (libTask, favTask, progTask)
            libraries = libResp.libraries ?? []
            let resolvedAuthors: [ReelDeckAuthor]
            if let flatAuthors = libResp.authors, !flatAuthors.isEmpty {
                resolvedAuthors = flatAuthors
            } else {
                resolvedAuthors = (libResp.libraries ?? []).flatMap { $0.authors ?? [] }
            }
            await rebuildAuthorCaches(from: resolvedAuthors)
            authors = resolvedAuthors
            if let favs { favoriteIDs = Set(favs) }
            if let progs { progressMap = progs }
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = "无法连接 ReelDeck（\(server)）\n\(error.localizedDescription)"
        }
    }

    func rescanLibrary() async {
        guard !isRescanning else { return }
        isRescanning = true
        defer { isRescanning = false }
        do {
            try await api.rescanLibrary(baseURL: baseURL)
            await reloadLibrary()
            showToast("已重新扫描 ReelDeck 媒体库")
        } catch {
            showToast("扫描失败：\(error.localizedDescription)")
        }
    }

    func updateServerURL(_ newURL: String) async {
        let norm = ReelDeckFormatters.normalizeBaseURL(newURL)
        baseURL = norm
        if let idx = serverProfiles.firstIndex(where: { $0.id == activeProfileID }) {
            serverProfiles[idx].baseURL = norm
            VideoServerProfileStore.save(
                profiles: serverProfiles,
                activeID: activeProfileID,
                profilesKey: "reeldeck_profiles_v1",
                activeIDKey: "reeldeck_active_profile_v1"
            )
        }
        libraries = []
        authors = []
        selectedLibraryId = nil
        await reloadLibrary()
    }

    func toggleFavorite(_ videoId: String) async {
        let wasFav = favoriteIDs.contains(videoId)
        if wasFav { favoriteIDs.remove(videoId) } else { favoriteIDs.insert(videoId) }
        do {
            let nowFav = try await api.toggleFavorite(baseURL: baseURL, videoId: videoId)
            if nowFav { favoriteIDs.insert(videoId) } else { favoriteIDs.remove(videoId) }
            showToast(nowFav ? "已收藏" : "已取消收藏")
        } catch {
            if wasFav { favoriteIDs.insert(videoId) } else { favoriteIDs.remove(videoId) }
            showToast("收藏同步失败")
        }
    }

    func recordProgress(videoId: String, time: Double, duration: Double?) {
        progressMap[videoId] = ReelDeckProgressItem(
            videoId: videoId,
            time: time,
            duration: duration,
            updatedAt: Date().timeIntervalSince1970 * 1000
        )
        let server = baseURL
        Task {
            await api.saveProgress(baseURL: server, videoId: videoId, time: time, duration: duration)
        }
    }

    func deleteVideos(ids: [String]) async -> [String] {
        guard !ids.isEmpty else { return [] }
        let res = await api.batchDeleteVideos(baseURL: baseURL, videoIds: ids)
        if !res.deleted.isEmpty {
            let deletedSet = Set(res.deleted)
            authors = authors.map { author in
                let remaining = (author.flatVideos ?? []).filter { !deletedSet.contains($0.id) }
                return ReelDeckAuthor(
                    id: author.id,
                    name: author.name,
                    libraryId: author.libraryId,
                    libraryName: author.libraryName,
                    coverUrl: author.coverUrl,
                    videoCount: remaining.count,
                    latestDate: author.latestDate,
                    flatVideos: remaining
                )
            }
            await rebuildAuthorCaches(from: authors)
            for id in res.deleted {
                favoriteIDs.remove(id)
                progressMap.removeValue(forKey: id)
            }
            if let session = activeSession {
                let remaining = session.videos.filter { !deletedSet.contains($0.id) }
                if remaining.isEmpty {
                    activeSession = nil
                } else {
                    let nextId = remaining.contains(where: { $0.id == session.initialVideoID }) ? session.initialVideoID : remaining[0].id
                    activeSession = ReelDeckPlayerSession(
                        author: session.author,
                        videos: remaining,
                        initialVideoID: nextId,
                        initialSeekSeconds: 0
                    )
                }
            }
            if res.failed.isEmpty {
                showToast("已删除 \(res.deleted.count) 个视频")
            } else {
                showToast("已删除 \(res.deleted.count) 个，失败 \(res.failed.count) 个")
            }
        } else {
            showToast("删除失败，请检查网络连接")
        }
        return res.deleted
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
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
}
