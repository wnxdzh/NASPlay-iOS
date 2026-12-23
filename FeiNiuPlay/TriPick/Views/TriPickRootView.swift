import SwiftUI

struct TriPickRootView: View {
    @EnvironmentObject private var viewModel: TriPickViewModel
    @Namespace private var heroNamespace

    private var showTabBar: Bool {
        if viewModel.selectedTab == .settings {
            return true
        }
        return viewModel.isChromeVisible
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch viewModel.selectedTab {
                case .explore:
                    ExploreView(heroNamespace: heroNamespace)
                case .cached:
                    CachedLibraryView(heroNamespace: heroNamespace)
                case .library:
                    FavoritesHistoryView(heroNamespace: heroNamespace)
                case .settings:
                    TriPickSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            floatingTabBar
                .offset(y: showTabBar ? 0 : 120)
                .opacity(showTabBar ? 1 : 0)
                .allowsHitTesting(showTabBar)
                .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showTabBar)
        }
        .overlay(alignment: .top) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .fullScreenCover(item: $viewModel.presentedSession) { session in
            Group {
                if session.initialItem.isVideoPlayable {
                    TriPickHeroVideoPlayerView(session: session)
                } else {
                    TriPickDetailView(item: session.initialItem)
                }
            }
            .environmentObject(viewModel)
            .environmentObject(viewModel.playerPool)
            .navigationTransition(.zoom(sourceID: session.heroSourceID, in: heroNamespace))
        }
        .task {
            await viewModel.initialLoadIfNeeded()
        }
    }

    private var floatingTabBar: some View {
        HStack(spacing: 4) {
            ForEach(TriPickMainTab.allCases) { tab in
                let isSelected = viewModel.selectedTab == tab
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        viewModel.selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            .symbolEffect(.bounce, value: isSelected)
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.5))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            Capsule().fill(.white.opacity(0.15))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }
}
