import SwiftUI

@main
struct FeiNiuPlayApp: App {
    @StateObject private var nasViewModel = AppViewModel()
    @StateObject private var triPickViewModel = TriPickViewModel()
    @StateObject private var galleryStore: GalleryLibraryStore
    @StateObject private var reelDeckViewModel = ReelDeckViewModel()
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeMode: FeiNiuAppMode
    @State private var pendingLaunchGallerySource: GalleryPluginSource?

    init() {
        let store = GalleryLibraryStore()
        _galleryStore = StateObject(wrappedValue: store)

        let raw = UserDefaults.standard.string(forKey: LaunchDefaultTarget.storageKey)
            ?? LaunchDefaultTarget.defaultRawValue
        switch LaunchDefaultTarget.resolve(raw, gallerySources: store.sources) {
        case .mode(let mode):
            _activeMode = State(initialValue: mode)
            _pendingLaunchGallerySource = State(initialValue: nil)
        case .gallery(let src):
            _activeMode = State(initialValue: .gallery)
            _pendingLaunchGallerySource = State(initialValue: src)
        }
    }

    var body: some Scene {
        WindowGroup {
            FeiNiuRootView(activeMode: $activeMode)
                .environmentObject(nasViewModel)
                .environmentObject(nasViewModel.playerPool)
                .environmentObject(triPickViewModel)
                .environmentObject(triPickViewModel.playerPool)
                .environmentObject(galleryStore)
                .environmentObject(reelDeckViewModel)
                .task {
                    if let src = pendingLaunchGallerySource {
                        pendingLaunchGallerySource = nil
                        await galleryStore.selectSource(src)
                    }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                nasViewModel.playerPool.setFeedVisible(
                    activeMode == .tiktoknas && nasViewModel.selectedTab == .feed
                )
                triPickViewModel.playerPool.setVisible(
                    activeMode == .tripick && triPickViewModel.presentedSession != nil
                )
            case .background, .inactive:
                nasViewModel.playerPool.setFeedVisible(false)
                triPickViewModel.playerPool.setVisible(false)
            @unknown default:
                break
            }
        }
    }
}
