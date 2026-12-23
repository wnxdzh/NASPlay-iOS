import SwiftUI

@main
struct FeiNiuPlayApp: App {
    @StateObject private var nasViewModel = AppViewModel()
    @StateObject private var triPickViewModel = TriPickViewModel()
    @StateObject private var galleryStore = GalleryLibraryStore()
    @StateObject private var reelDeckViewModel = ReelDeckViewModel()
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("feiniu_active_mode_v2") private var activeModeRaw: String = FeiNiuAppMode.gallery.rawValue

    private var activeMode: FeiNiuAppMode {
        FeiNiuAppMode(rawValue: activeModeRaw) ?? .gallery
    }

    var body: some Scene {
        WindowGroup {
            FeiNiuRootView(
                activeMode: Binding(
                    get: { activeMode },
                    set: { activeModeRaw = $0.rawValue }
                )
            )
            .environmentObject(nasViewModel)
            .environmentObject(nasViewModel.playerPool)
            .environmentObject(triPickViewModel)
            .environmentObject(triPickViewModel.playerPool)
            .environmentObject(galleryStore)
            .environmentObject(reelDeckViewModel)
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
