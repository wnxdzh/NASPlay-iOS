import XCTest
@testable import FeiNiuPlay

final class MockFeiNiuURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class FeiNiuPlayTests: XCTestCase {

    func testOptionAChromePolicyHidesSwitcherDuringPlayback() {
        // TikTokNAS full-screen feed hides top switcher while watching
        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tiktoknas,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: false
            )
        )
        // Tapping video center or pausing reveals top switcher cleanly
        XCTAssertTrue(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tiktoknas,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: true,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: false
            )
        )
        XCTAssertTrue(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tiktoknas,
                nasTab: .library,
                nasFeedHasVideos: true,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: false
            )
        )

        // TriPick hides top switcher when full-screen player/detail is presented or when scrolling down
        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tripick,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: true
            )
        )
        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tripick,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: false,
                triPickHasPresentation: false
            )
        )
        XCTAssertTrue(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .tripick,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .settings,
                triPickChromeVisible: false,
                triPickHasPresentation: false
            )
        )
    }

    func testSharedStreamCacheSchemeAndLRUEviction() throws {
        let u = URL(string: "http://192.168.1.100:8765/api/stream/pektino?id=1")!
        let custom = StreamCacheURLRewrite.cacheURL(for: u)
        XCTAssertEqual(custom?.scheme, "fnstream-http")
        XCTAssertEqual(StreamCacheURLRewrite.originalURL(for: custom!), u)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FeiNiuPlayCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StreamingCacheStore(directoryURL: tempDir, maxTotalBytes: 24, maxSingleFileBytes: 20)
        let k1 = StreamingCacheStore.cacheKey(for: u)
        let p1 = store.partFileURL(forKey: k1, sessionID: "s1")
        try Data(repeating: 0x11, count: 16).write(to: p1)
        XCTAssertTrue(store.promotePart(partURL: p1, forKey: k1, metadata: StreamHTTPMetadata(totalLength: 16, contentUTI: "public.mpeg-4", isByteRangeSupported: true, lastAccess: 10)))

        let u2 = URL(string: "http://192.168.1.100:13000/direct-videos/test.mp4")!
        let k2 = StreamingCacheStore.cacheKey(for: u2)
        let p2 = store.partFileURL(forKey: k2, sessionID: "s2")
        try Data(repeating: 0x22, count: 16).write(to: p2)
        XCTAssertTrue(store.promotePart(partURL: p2, forKey: k2, metadata: StreamHTTPMetadata(totalLength: 16, contentUTI: "public.mpeg-4", isByteRangeSupported: true, lastAccess: 20)))

        XCTAssertNil(store.completedFile(forKey: k1))
        XCTAssertNotNil(store.completedFile(forKey: k2))
    }

    @MainActor
    func testBothPlayerPoolsScrubAndOriginPriority() throws {
        let nasPool = VideoPlayerPool()
        let v = VideoItem(id: 1, title: "NAS", path: "/videos/a.mp4", duration: 120)
        nasPool.activate(video: v, neighbors: [], baseURL: "http://192.168.1.100:13000")
        nasPool.beginScrubbing()
        XCTAssertTrue(nasPool.isScrubbing)
        nasPool.previewScrub(to: 35.0)
        XCTAssertEqual(nasPool.currentTime, 35.0, accuracy: 0.01)
        nasPool.endScrubbing(commitTarget: 36.0)
        XCTAssertFalse(nasPool.isScrubbing)
        nasPool.tearDownAll()

        let tpPool = TriPickPlayerPool()
        let item = TriPickItem(source: "pektino", itemId: "k1", title: "@a", duration: 100, videoURL: "https://video.twimg.com/a.mp4", playable: true)
        tpPool.activate(item: item, neighbors: [], baseURL: "http://192.168.1.100:8765")
        tpPool.beginScrubbing()
        XCTAssertTrue(tpPool.isScrubbing)
        tpPool.previewScrub(to: 48.0)
        XCTAssertEqual(tpPool.currentTime, 48.0, accuracy: 0.01)
        tpPool.endScrubbing(commitTarget: 49.0)
        XCTAssertFalse(tpPool.isScrubbing)
        tpPool.tearDownAll()

        let entry = CachedVideoEntry(
            key: "SAMPLE_KEY_001",
            file: "SAMPLE_KEY_001.mp4",
            size: 2996915,
            title: "@sample_user",
            source: "pektino",
            addedAt: 1797839063,
            exists: true,
            mediaId: "1000000000000000001",
            tweet: "https://x.com/sample_user/status/1000000000000000002",
            page: "https://example.com/movie/SAMPLE_KEY_001",
            account: "sample_user"
        )
        XCTAssertEqual(entry.toPlayableItem().preferredOriginURL, "https://x.com/sample_user/status/1000000000000000002")
    }

    @MainActor
    func testUnifiedGalleryIntegrationDefaultsAndLazyLaunch() {
        let defs = GalleryPluginSource.defaults
        XCTAssertEqual(defs.count, 3)
        XCTAssertEqual(defs[0].baseURL, "http://192.168.1.100:5010")
        XCTAssertEqual(defs[1].baseURL, "http://192.168.1.101:5010")
        XCTAssertEqual(defs[2].baseURL, "http://192.168.1.101:25600")
        XCTAssertEqual(defs[2].kind, .komga)

        let store = GalleryLibraryStore()
        XCTAssertNil(store.activeSource)
        XCTAssertTrue(store.authors.isEmpty)

        let client = GallerySourceClient()
        let keySrc = GalleryPluginSource(
            id: "k1",
            name: "Komga",
            kind: .komga,
            baseURL: "http://192.168.1.101:25600",
            username: "",
            password: "",
            apiKey: "tok123",
            preferredMode: .pagedRTL,
            isBuiltIn: true
        )
        XCTAssertEqual(client.authHeaders(for: keySrc)["X-API-Key"], "tok123")

        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .gallery,
                nasTab: .feed,
                nasFeedHasVideos: true,
                nasOverlayVisible: true,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: false
            )
        )

        // Edge handle stays visible across modes, but hides during TriPick full-screen player
        // or while sidebar / quick-switch sheet is open to avoid gesture conflicts.
        XCTAssertTrue(
            FeiNiuChromePolicy.shouldShowEdgeHandle(
                mode: .gallery,
                triPickHasPresentation: false,
                sidebarOpen: false,
                quickSwitchOpen: false
            )
        )
        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowEdgeHandle(
                mode: .tripick,
                triPickHasPresentation: true,
                sidebarOpen: false,
                quickSwitchOpen: false
            )
        )
        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowEdgeHandle(
                mode: .tiktoknas,
                triPickHasPresentation: false,
                sidebarOpen: false,
                quickSwitchOpen: true
            )
        )

        // Long-press configurable speed rates (2x / 3x / 4x) & one-handed scrub curve
        XCTAssertEqual(LongPressSpeedOption.allCases.map(\.rawValue), [2.0, 3.0, 4.0])
        let pool = VideoPlayerPool()
        pool.longPressSpeedRate = 3.0
        pool.setSpeedBoost(true)
        XCTAssertEqual(pool.effectiveRate, 3.0, accuracy: 0.01)
        pool.longPressSpeedRate = 4.0
        XCTAssertEqual(pool.effectiveRate, 4.0, accuracy: 0.01)
        pool.setSpeedBoost(false)
        VideoScrubMath.saveLongPressRate(2.0)

        let oneHandedTarget = VideoScrubMath.targetSeconds(
            baseSeconds: 0,
            duration: 100,
            dx: 140,
            containerWidth: 393
        )
        XCTAssertGreaterThan(oneHandedTarget, 45.0)
    }

    @MainActor
    func testReelDeckSortingAndDefaults() {
        XCTAssertEqual(ReelDeckDefaults.defaultBaseURL, "http://192.168.1.100:3000")
        XCTAssertEqual(ReelDeckFormatters.normalizeBaseURL("192.168.1.50:3000/"), "http://192.168.1.50:3000")

        let newer = ReelDeckVideo(
            id: "v1",
            authorId: "a1",
            authorName: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            filename: "2026.11.22 Demo.mp4",
            title: "2026.11.22 Demo",
            dateLabel: "2026.11.22",
            dateSortKey: 20261122,
            folderPath: "",
            streamUrl: "/api/stream?id=v1",
            posterUrl: "/api/thumb?id=v1",
            sizeBytes: 1000,
            mtimeMs: 1000
        )
        let olderShortYear = ReelDeckVideo(
            id: "v2",
            authorId: "a1",
            authorName: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            filename: "24.07 Demo.mp4",
            title: "24.07 Demo",
            dateLabel: nil,
            dateSortKey: 0,
            folderPath: "",
            streamUrl: "/api/stream?id=v2",
            posterUrl: "/api/thumb?id=v2",
            sizeBytes: 1000,
            mtimeMs: 2000
        )
        let compact6 = ReelDeckVideo(
            id: "v3",
            authorId: "a1",
            authorName: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            filename: "202505 Demo.mp4",
            title: "202505 Demo",
            dateLabel: nil,
            dateSortKey: 0,
            folderPath: "",
            streamUrl: "/api/stream?id=v3",
            posterUrl: "/api/thumb?id=v3",
            sizeBytes: 1000,
            mtimeMs: 1_750_000_000_000
        )
        let folderDated = ReelDeckVideo(
            id: "v4",
            authorId: "a1",
            authorName: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            filename: "clip.mp4",
            title: "clip",
            dateLabel: nil,
            dateSortKey: 0,
            folderPath: "[2024-06-13] Set",
            streamUrl: "/api/stream?id=v4",
            posterUrl: "/api/thumb?id=v4",
            sizeBytes: 1000,
            mtimeMs: 1_790_000_000_000
        )
        let undated = ReelDeckVideo(
            id: "v5",
            authorId: "a1",
            authorName: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            filename: "random.mp4",
            title: "random",
            dateLabel: nil,
            dateSortKey: 0,
            folderPath: "",
            streamUrl: "/api/stream?id=v5",
            posterUrl: "/api/thumb?id=v5",
            sizeBytes: 1000,
            mtimeMs: 1_900_000_000_000
        )
        XCTAssertEqual(olderShortYear.effectiveSortKey, 20240700)
        XCTAssertEqual(compact6.effectiveSortKey, 20250500)
        XCTAssertEqual(folderDated.effectiveSortKey, 20240613)
        XCTAssertGreaterThan(newer.effectiveSortKey, olderShortYear.effectiveSortKey)

        let vm = ReelDeckViewModel()
        let author = ReelDeckAuthor(
            id: "a1",
            name: "Author",
            libraryId: "l1",
            libraryName: "Lib",
            coverUrl: nil,
            videoCount: 5,
            latestDate: "2026.11.22",
            flatVideos: [undated, olderShortYear, folderDated, compact6, newer]
        )
        // Dated videos must always rank newest-first above undated ones even when undated has newer mtimeMs
        XCTAssertEqual(vm.sortedVideos(for: author).map(\.id), ["v1", "v3", "v2", "v4", "v5"])

        XCTAssertFalse(
            FeiNiuChromePolicy.shouldShowTopSwitcher(
                mode: .reeldeck,
                nasTab: .feed,
                nasFeedHasVideos: false,
                nasOverlayVisible: false,
                nasUserPaused: false,
                triPickTab: .explore,
                triPickChromeVisible: true,
                triPickHasPresentation: false
            )
        )

        let key = "test_profiles_\(UUID().uuidString)"
        let activeKey = "test_active_\(UUID().uuidString)"
        let loaded = VideoServerProfileStore.load(
            profilesKey: key,
            activeIDKey: activeKey,
            legacyBaseURL: "192.168.1.99:3000",
            defaultName: "Test",
            normalize: ReelDeckFormatters.normalizeBaseURL
        )
        XCTAssertEqual(loaded.profiles.count, 1)
        XCTAssertEqual(loaded.profiles[0].baseURL, "http://192.168.1.99:3000")
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: activeKey)

        // Default cold launch target should default to TriPick, or resolve configured modes / gallery sources
        XCTAssertEqual(LaunchDefaultTarget.defaultRawValue, "tripick")
        XCTAssertEqual(LaunchDefaultTarget.resolve("tripick", gallerySources: defs), .mode(.tripick))
        XCTAssertEqual(LaunchDefaultTarget.resolve("reeldeck", gallerySources: defs), .mode(.reeldeck))
        XCTAssertEqual(LaunchDefaultTarget.resolve("tiktoknas", gallerySources: defs), .mode(.tiktoknas))
        XCTAssertEqual(LaunchDefaultTarget.resolve("gallery", gallerySources: defs), .mode(.tripick))
        XCTAssertEqual(LaunchDefaultTarget.resolve("gallery:\(defs[0].id)", gallerySources: defs), .gallery(defs[0]))
    }
}
