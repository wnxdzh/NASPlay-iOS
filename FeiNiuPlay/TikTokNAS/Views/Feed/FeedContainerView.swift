import SwiftUI

struct FeedContainerView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var playerPool: VideoPlayerPool

    @State private var showSearchSheet = false
    @State private var detailVideo: VideoItem?

    private var shouldShowHeader: Bool {
        if viewModel.displayedVideos.isEmpty {
            return true
        }
        return viewModel.isFeedOverlayVisible || playerPool.isUserPaused
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if viewModel.isLoading && viewModel.allVideos.isEmpty {
                loadingStateView
            } else if let error = viewModel.errorMessage, viewModel.allVideos.isEmpty {
                errorStateView(error)
            } else if viewModel.displayedVideos.isEmpty {
                emptyStateView
            } else {
                pagingReelView
            }

            if shouldShowHeader || playerPool.isSpeedBoostActive {
                topFloatingHeader
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: shouldShowHeader)
        .sheet(isPresented: $showSearchSheet) {
            FeedFilterSearchSheet()
                .environmentObject(viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $detailVideo) { video in
            VideoDetailSheet(video: video)
                .environmentObject(viewModel)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private var pagingReelView: some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.displayedVideos) { video in
                        VideoReelCell(
                            video: video,
                            isActive: viewModel.activeVideoID == video.id,
                            onShowDetails: { detailVideo = video }
                        )
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .id(video.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $viewModel.activeVideoID)
            .onChange(of: viewModel.activeVideoID) { _, newID in
                viewModel.handleActiveVideoChanged(newID)
            }
        }
        .ignoresSafeArea()
    }

    private var topFloatingHeader: some View {
        VStack(spacing: 8) {
            if shouldShowHeader {
                HStack(spacing: 10) {
                    // Sort Mode Pills (推荐 / 最新 / 收藏)
                    HStack(spacing: 2) {
                        ForEach(FeedSortMode.allCases) { mode in
                            let active = viewModel.sortMode == mode
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    viewModel.sortMode = mode
                                }
                            } label: {
                                Text(mode.title)
                                    .font(.system(size: 13, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? .white : .white.opacity(0.62))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background {
                                        if active {
                                            Capsule().fill(.white.opacity(0.18))
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))

                    Spacer(minLength: 4)

                    // Folder Filter Menu
                    if viewModel.availableFolders.count > 1 {
                        Menu {
                            ForEach(viewModel.availableFolders, id: \.name) { folder in
                                Button {
                                    viewModel.selectedFolder = folder.name
                                } label: {
                                    HStack {
                                        Text("\(folder.name) (\(folder.count))")
                                        if viewModel.selectedFolder == folder.name {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(viewModel.selectedFolder)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                        }
                    }

                    // Long-Press Speed Rate Selector (2x / 3x / 4x)
                    Menu {
                        ForEach(LongPressSpeedOption.allCases) { opt in
                            Button {
                                playerPool.longPressSpeedRate = opt.rawValue
                            } label: {
                                HStack {
                                    Text("长按 \(opt.label) 倍速")
                                    if Int(playerPool.longPressSpeedRate) == Int(opt.rawValue) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Text("长按\(Int(playerPool.longPressSpeedRate))×")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                    }

                    // Shuffle Button
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.reshuffleFeed()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                    }

                    // Search Button
                    Button {
                        showSearchSheet = true
                    } label: {
                        Image(systemName: viewModel.searchQuery.isEmpty ? "magnifyingglass" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(viewModel.searchQuery.isEmpty ? .white : Color.accentColor)
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                    }
                }
                .padding(.horizontal, 14)
            }

            if playerPool.isSpeedBoostActive {
                HStack(spacing: 6) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("\(Int(playerPool.longPressSpeedRate)).0× 倍速快进中")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .transition(.scale.combined(with: .opacity))
            }

            Spacer()
        }
        .padding(.top, shouldShowHeader ? 50 : 6)
    }

    private var loadingStateView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            Text("正在连接飞牛 NAS 视频库…")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
            Text(viewModel.baseURL)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.35))
        }
    }

    private func errorStateView(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "externaldrive.badge.wifi")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(Color.accentColor)

            Text("未能连接飞牛 NAS")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.reloadLibrary(reshuffle: true) }
                } label: {
                    Label("重新连接", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }

                Button {
                    viewModel.selectedTab = .settings
                } label: {
                    Label("配置地址", systemImage: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: viewModel.sortMode == .favorites ? "heart.slash" : "film.stack")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.white.opacity(0.38))

            Text(viewModel.sortMode == .favorites ? "暂无收藏视频" : "当前筛选条件下没有视频")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))

            if viewModel.selectedFolder != "全部" || !viewModel.searchQuery.isEmpty || viewModel.sortMode == .favorites {
                Button {
                    viewModel.selectedFolder = "全部"
                    viewModel.searchQuery = ""
                    viewModel.sortMode = .shuffle
                } label: {
                    Text("重置筛选条件")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.white.opacity(0.14), in: Capsule())
                }
            }
        }
    }
}

private struct FeedFilterSearchSheet: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("关键词搜索") {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("搜索标题或目录名…", text: $viewModel.searchQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !viewModel.searchQuery.isEmpty {
                            Button {
                                viewModel.searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("按飞牛目录筛选（共 \(viewModel.allVideos.count) 部）") {
                    ForEach(viewModel.availableFolders, id: \.name) { folder in
                        Button {
                            viewModel.selectedFolder = folder.name
                            dismiss()
                        } label: {
                            HStack {
                                Label(folder.name, systemImage: folder.name == "全部" ? "sparkles.rectangle.stack" : "folder")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(folder.count)")
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if viewModel.selectedFolder == folder.name {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.bold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("筛选与搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
