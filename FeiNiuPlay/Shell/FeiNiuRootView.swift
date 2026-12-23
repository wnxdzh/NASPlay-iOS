import SwiftUI

enum FeiNiuAppMode: String, CaseIterable, Identifiable {
    case gallery
    case tiktoknas
    case tripick
    case reeldeck

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gallery: return "本地图库"
        case .tiktoknas: return "NAS片库"
        case .tripick: return "TriPick"
        case .reeldeck: return "ReelDeck"
        }
    }

    var icon: String {
        switch self {
        case .gallery: return "photo.stack.fill"
        case .tiktoknas: return "play.rectangle.on.rectangle.fill"
        case .tripick: return "sparkles.tv.fill"
        case .reeldeck: return "play.square.stack.fill"
        }
    }
}

enum FeiNiuChromePolicy {
    static func shouldShowTopSwitcher(
        mode: FeiNiuAppMode,
        nasTab: MainTab,
        nasFeedHasVideos: Bool,
        nasOverlayVisible: Bool,
        nasUserPaused: Bool,
        triPickTab: TriPickMainTab,
        triPickChromeVisible: Bool,
        triPickHasPresentation: Bool
    ) -> Bool {
        switch mode {
        case .gallery:
            return false // GalleryShelfView has its own native top-left ☰ button
        case .tiktoknas:
            if nasTab != .feed { return true }
            if !nasFeedHasVideos { return true }
            return nasOverlayVisible || nasUserPaused
        case .tripick:
            if triPickHasPresentation { return false }
            if triPickTab == .settings { return true }
            return triPickChromeVisible
        case .reeldeck:
            return false // ReelDeckRootView provides its own native toolbar sidebar button
        }
    }

    /// Hide the right-edge quick-switch handle whenever it could conflict with
    /// TriPick's right-edge swipe-back gesture or when a drawer/sheet is already open.
    static func shouldShowEdgeHandle(
        mode: FeiNiuAppMode,
        triPickHasPresentation: Bool,
        sidebarOpen: Bool,
        quickSwitchOpen: Bool
    ) -> Bool {
        if sidebarOpen || quickSwitchOpen { return false }
        if mode == .tripick && triPickHasPresentation { return false }
        return true
    }
}

struct FeiNiuRootView: View {
    @Binding var activeMode: FeiNiuAppMode

    @EnvironmentObject private var nasViewModel: AppViewModel
    @EnvironmentObject private var nasPlayerPool: VideoPlayerPool
    @EnvironmentObject private var triPickViewModel: TriPickViewModel
    @EnvironmentObject private var triPickPlayerPool: TriPickPlayerPool
    @EnvironmentObject private var galleryStore: GalleryLibraryStore
    @EnvironmentObject private var reelDeckViewModel: ReelDeckViewModel

    @State private var sidebarOpen = false
    @State private var quickSwitchOpen = false
    @State private var inGalleryDetail = false
    @State private var previousMode: FeiNiuAppMode? = nil
    @State private var showAddGallerySource = false
    @State private var editingGallerySource: GalleryPluginSource?
    @State private var showAddVideoServer = false
    @State private var editingVideoServer: (kind: VideoSourceKind, profile: VideoServerProfile)?
    @State private var recentReaderLaunch: GalleryReaderLaunchContext?

    private var showEdgeHandle: Bool {
        FeiNiuChromePolicy.shouldShowEdgeHandle(
            mode: activeMode,
            triPickHasPresentation: triPickViewModel.presentedSession != nil,
            sidebarOpen: sidebarOpen,
            quickSwitchOpen: quickSwitchOpen
        )
    }

    private var isFullscreenVideoPlaying: Bool {
        activeMode == .tiktoknas && nasViewModel.selectedTab == .feed && !showVideoSidebarTrigger
    }

    private var showVideoSidebarTrigger: Bool {
        FeiNiuChromePolicy.shouldShowTopSwitcher(
            mode: activeMode,
            nasTab: nasViewModel.selectedTab,
            nasFeedHasVideos: !nasViewModel.displayedVideos.isEmpty,
            nasOverlayVisible: nasViewModel.isFeedOverlayVisible,
            nasUserPaused: nasPlayerPool.isUserPaused,
            triPickTab: triPickViewModel.selectedTab,
            triPickChromeVisible: triPickViewModel.isChromeVisible,
            triPickHasPresentation: triPickViewModel.presentedSession != nil
        )
    }

    private var allowLeftEdgeSidebarGesture: Bool {
        switch activeMode {
        case .gallery:
            return true
        case .tiktoknas:
            return nasViewModel.selectedTab != .feed
        case .tripick:
            return triPickViewModel.presentedSession == nil
        case .reeldeck:
            return reelDeckViewModel.activeSession == nil
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            activeContentView
                .overlay(alignment: .topLeading) {
                    if showVideoSidebarTrigger {
                        Button {
                            openSidebar()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.system(size: 13, weight: .bold))
                                Text(activeMode.title)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(.white.opacity(0.24), lineWidth: 0.7))
                        }
                        .padding(.leading, 12)
                        .padding(.top, 6)
                        .transition(.opacity)
                    }
                }
                .overlay {
                    if showEdgeHandle {
                        GlobalRightEdgeHandleOverlay(dimmed: isFullscreenVideoPlaying) {
                            quickSwitchOpen = true
                        }
                    }
                }

            if sidebarOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { closeSidebar() }
                    .transition(.opacity)
                    .zIndex(20)

                FeiNiuSidebarDrawer(
                    activeMode: $activeMode,
                    isOpen: $sidebarOpen,
                    galleryStore: galleryStore,
                    nasViewModel: nasViewModel,
                    triPickViewModel: triPickViewModel,
                    reelDeckViewModel: reelDeckViewModel,
                    onSelectVideoMode: { mode in
                        switchMode(to: mode)
                    },
                    onSelectGallerySource: { src in
                        switchMode(to: .gallery)
                        Task { await galleryStore.selectSource(src) }
                    },
                    onAddSource: { showAddGallerySource = true },
                    onEditSource: { src in editingGallerySource = src },
                    onAddVideoServer: {
                        editingVideoServer = nil
                        showAddVideoServer = true
                    },
                    onEditVideoServer: { kind, prof in
                        editingVideoServer = (kind, prof)
                        showAddVideoServer = true
                    },
                    onOpenRecent: { prog in
                        switchMode(to: .gallery)
                        Task { await launchRecent(prog) }
                    }
                )
                .transition(.move(edge: .leading))
                .zIndex(30)
            }

            if let toast = galleryStore.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.8), in: Capsule())
                        .padding(.bottom, 28)
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .zIndex(40)
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.88), value: showVideoSidebarTrigger)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { val in
                    if !sidebarOpen && allowLeftEdgeSidebarGesture && val.startLocation.x < 30 && val.translation.width > 50 {
                        openSidebar()
                    } else if sidebarOpen && val.translation.width < -50 {
                        closeSidebar()
                    }
                }
        )
        .onChange(of: activeMode) { _, newMode in
            syncPoolsForMode(newMode, pausedByOverlay: sidebarOpen || quickSwitchOpen)
        }
        .onChange(of: sidebarOpen) { _, open in
            syncPoolsForMode(activeMode, pausedByOverlay: open || quickSwitchOpen)
        }
        .onChange(of: quickSwitchOpen) { _, open in
            syncPoolsForMode(activeMode, pausedByOverlay: sidebarOpen || open)
        }
        .onAppear {
            syncPoolsForMode(activeMode, pausedByOverlay: sidebarOpen || quickSwitchOpen)
        }
        .onReceive(NotificationCenter.default.publisher(for: .nasPlayOpenQuickSwitch)) { _ in
            sidebarOpen = false
            quickSwitchOpen = true
        }
        .sheet(isPresented: $quickSwitchOpen) {
            QuickSwitchBottomSheet(
                activeMode: activeMode,
                previousMode: previousMode,
                galleryStore: galleryStore,
                nasViewModel: nasViewModel,
                triPickViewModel: triPickViewModel,
                reelDeckViewModel: reelDeckViewModel,
                onSelectVideoMode: { mode in
                    switchMode(to: mode)
                },
                onSelectGallerySource: { src in
                    switchMode(to: .gallery)
                    Task { await galleryStore.selectSource(src) }
                },
                onOpenFullSidebar: {
                    openSidebar()
                },
                onAddSource: {
                    showAddGallerySource = true
                },
                onAddVideoServer: {
                    editingVideoServer = nil
                    showAddVideoServer = true
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showAddVideoServer) {
            AddVideoServerSourceSheet(
                initialKind: editingVideoServer?.kind ?? .reeldeck,
                editingProfile: editingVideoServer?.profile
            ) { kind, profile in
                switch kind {
                case .reeldeck:
                    Task {
                        await reelDeckViewModel.upsertServerProfile(profile)
                        switchMode(to: .reeldeck)
                    }
                case .tiktoknas:
                    Task {
                        await nasViewModel.upsertServerProfile(profile)
                        switchMode(to: .tiktoknas)
                    }
                case .tripick:
                    Task {
                        await triPickViewModel.upsertServerProfile(profile)
                        switchMode(to: .tripick)
                    }
                }
            }
        }
        .sheet(isPresented: $showAddGallerySource) {
            GalleryAddEditSourceSheet { newSrc in
                galleryStore.upsertSource(newSrc)
            }
        }
        .sheet(item: $editingGallerySource) { src in
            GalleryAddEditSourceSheet(existing: src) { updated in
                galleryStore.upsertSource(updated)
                if galleryStore.activeSource?.id == updated.id {
                    Task { await galleryStore.selectSource(updated) }
                }
            }
        }
        .fullScreenCover(item: $recentReaderLaunch) { ctx in
            GalleryReaderView(store: galleryStore, context: ctx)
        }
    }

    @ViewBuilder
    private var activeContentView: some View {
        switch activeMode {
        case .gallery:
            GalleryShelfView(
                store: galleryStore,
                isInDetail: $inGalleryDetail,
                onOpenSidebar: openSidebar,
                onOpenQuickSwitch: { quickSwitchOpen = true },
                onAddSource: { showAddGallerySource = true },
                onEditSource: { src in editingGallerySource = src }
            )
        case .tiktoknas:
            MainTabView()
                .preferredColorScheme(.dark)
        case .tripick:
            TriPickRootView()
                .preferredColorScheme(.dark)
        case .reeldeck:
            ReelDeckRootView(onOpenSidebar: openSidebar)
                .preferredColorScheme(.dark)
        }
    }

    private func openSidebar() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            sidebarOpen = true
        }
    }

    private func closeSidebar() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            sidebarOpen = false
        }
    }

    private func switchMode(to mode: FeiNiuAppMode) {
        if activeMode != mode {
            previousMode = activeMode
        }
        inGalleryDetail = false
        if activeMode == .gallery && mode != .gallery {
            GalleryImagePipeline.shared.clearPageRAMCache()
        }
        activeMode = mode
    }

    private func syncPoolsForMode(_ mode: FeiNiuAppMode, pausedByOverlay: Bool) {
        if pausedByOverlay {
            nasPlayerPool.setFeedVisible(false)
            triPickPlayerPool.setVisible(false)
            return
        }
        switch mode {
        case .gallery:
            nasPlayerPool.setFeedVisible(false)
            triPickPlayerPool.tearDownAll()
        case .tiktoknas:
            triPickPlayerPool.tearDownAll()
            nasPlayerPool.setFeedVisible(nasViewModel.selectedTab == .feed)
        case .tripick:
            nasPlayerPool.setFeedVisible(false)
            triPickPlayerPool.setVisible(triPickViewModel.presentedSession != nil)
        case .reeldeck:
            nasPlayerPool.setFeedVisible(false)
            triPickPlayerPool.tearDownAll()
        }
    }

    private func launchRecent(_ prog: GalleryReadingProgress) async {
        guard let src = galleryStore.sources.first(where: { $0.id == prog.sourceId }) else { return }
        await galleryStore.selectSource(src)
        let author = galleryStore.authors.first(where: { $0.id == prog.authorId })
            ?? GalleryAuthor(id: prog.authorId, name: prog.authorName, coverURL: nil, latestDate: nil, volumeCount: 1, imageCount: 1)
        do {
            let vols = try await galleryStore.client.fetchVolumes(source: src, author: author)
            guard let target = vols.first(where: { $0.id == prog.volumeId }) ?? vols.first else { return }
            recentReaderLaunch = GalleryReaderLaunchContext(
                source: src,
                author: author,
                volumes: vols,
                initialVolume: target,
                initialIndex: prog.imageIndex
            )
        } catch {
            galleryStore.showToast(error.localizedDescription)
        }
    }
}
