import SwiftUI

private struct ScrollChromeMetrics: Equatable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let containerHeight: CGFloat
}

struct ExploreView: View {
    let heroNamespace: Namespace.ID

    @EnvironmentObject private var viewModel: TriPickViewModel
    @Environment(\.horizontalSizeClass) private var hSizeClass

    @State private var searchDraft: String = ""
    @State private var showSearchField: Bool = false
    @State private var headerHeight: CGFloat = 132

    private var gridColumns: [GridItem] {
        let count = hSizeClass == .regular ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    private var showTopBar: Bool {
        viewModel.isChromeVisible || showSearchField || (viewModel.items.isEmpty && !viewModel.isLoading)
    }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.14),
                    Color(red: 0.04, green: 0.05, blue: 0.08),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 12) {
                    // Fixed top spacer matching collapsible floating header height -> zero scroll offset jump!
                    Color.clear
                        .frame(height: max(88, headerHeight + 6))

                    if viewModel.isLoading && viewModel.items.isEmpty {
                        skeletonGrid
                    } else if let error = viewModel.errorMessage, viewModel.items.isEmpty {
                        errorBanner(error)
                    } else if viewModel.visibleExploreItems.isEmpty {
                        ContentUnavailableView(
                            "暂无内容",
                            systemImage: "film.stack",
                            description: Text("尝试切换榜单或清空搜索关键词")
                        )
                        .padding(.top, 48)
                    } else {
                        cardsGrid
                    }
                }
                .padding(.bottom, 96)
            }
            .onScrollGeometryChange(for: ScrollChromeMetrics.self) { geo in
                ScrollChromeMetrics(
                    offsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    containerHeight: geo.containerSize.height
                )
            } action: { oldVal, newVal in
                guard !showSearchField else { return }
                viewModel.handleScrollChange(
                    oldOffset: oldVal.offsetY,
                    newOffset: newVal.offsetY,
                    contentHeight: newVal.contentHeight,
                    containerHeight: newVal.containerHeight
                )
            }
            .refreshable {
                viewModel.resetChromeVisibility()
                await viewModel.reloadExplore()
            }

            // Collapsible Apple Glass Top Chrome (slides cleanly off top when scrolling down)
            floatingTopChrome
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    if newHeight > 40 {
                        headerHeight = newHeight
                    }
                }
                .offset(y: showTopBar ? 0 : -(headerHeight + 80))
                .opacity(showTopBar ? 1 : 0)
                .allowsHitTesting(showTopBar)
                .animation(.spring(response: 0.3, dampingFraction: 0.88), value: showTopBar)

            if !showTopBar {
                LinearGradient(
                    colors: [Color(red: 0.04, green: 0.05, blue: 0.08).opacity(0.84), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 62)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    private var floatingTopChrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Text("TriPick")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    if let ms = viewModel.latencyMs {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(red: 0.22, green: 0.85, blue: 0.54))
                                .frame(width: 6, height: 6)
                            Text("\(ms)ms")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.08), in: Capsule())
                    }
                }

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                        showSearchField.toggle()
                    }
                } label: {
                    Image(systemName: showSearchField || !viewModel.searchQuery.isEmpty ? "magnifyingglass.circle.fill" : "magnifyingglass")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(viewModel.searchQuery.isEmpty ? .white.opacity(0.9) : Color.accentColor)
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.08), in: Circle())
                }

                Button {
                    Task { await viewModel.reloadExplore() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.08), in: Circle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 6)

            if showSearchField {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    TextField("搜索账号 / 标题 / 关键词…", text: $searchDraft)
                        .font(.system(size: 14))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            viewModel.searchQuery = searchDraft
                            Task { await viewModel.reloadExplore() }
                        }

                    if !searchDraft.isEmpty {
                        Button {
                            searchDraft = ""
                            viewModel.searchQuery = ""
                            Task { await viewModel.reloadExplore() }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button("取消") {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                            showSearchField = false
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            sourceTabsHeader
            subFilterStrip
                .padding(.bottom, 8)

            Divider().overlay(.white.opacity(0.08))
        }
        .background(.ultraThinMaterial)
    }

    private var sourceTabsHeader: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ExploreFeedTab.allCases) { tab in
                    let active = viewModel.exploreTab == tab
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                            viewModel.exploreTab = tab
                        }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 13.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .black : .white.opacity(0.78))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background {
                                if active {
                                    Capsule().fill(.white)
                                } else {
                                    Capsule().fill(.white.opacity(0.08))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
    }

    private var subFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                switch viewModel.exploreTab {
                case .pektino:
                    let tabs = [("daily", "日榜"), ("weekly", "周榜"), ("monthly", "月榜"), ("all", "总榜"), ("trending", "飙升"), ("treasure", "宝藏")]
                    ForEach(tabs, id: \.0) { code, title in
                        filterChip(title: title, selected: viewModel.pektinoTab == code, tint: TriPickSource.pektino.badgeColor) {
                            viewModel.pektinoTab = code
                            Task { await viewModel.reloadExplore() }
                        }
                    }
                    Menu {
                        ForEach([("favorite", "按点赞"), ("pv", "按播放"), ("time", "按时长"), ("created", "最近添加")], id: \.0) { k, label in
                            Button {
                                viewModel.pektinoSort = k
                                Task { await viewModel.reloadExplore() }
                            } label: {
                                Label(label, systemImage: viewModel.pektinoSort == k ? "checkmark" : "arrow.up.arrow.down")
                            }
                        }
                    } label: {
                        Label("排序", systemImage: "line.3.horizontal.decrease")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(.white.opacity(0.08), in: Capsule())
                    }

                case .all:
                    filterChip(title: "全部来源", selected: viewModel.allSourceFilter == nil, tint: .white) {
                        viewModel.allSourceFilter = nil
                    }
                    ForEach([TriPickSource.pektino, .twiclip, .gofile, .linkex]) { src in
                        filterChip(title: src.displayName, selected: viewModel.allSourceFilter == src, tint: src.badgeColor) {
                            viewModel.allSourceFilter = src
                        }
                    }

                case .twiclip:
                    let boards = [("heat", "热度榜"), ("1d", "24小时"), ("7d", "7天"), ("30d", "30天"), ("newest", "最新"), ("all", "全部")]
                    ForEach(boards, id: \.0) { code, title in
                        filterChip(title: title, selected: viewModel.twiclipBoard == code, tint: TriPickSource.twiclip.badgeColor) {
                            viewModel.twiclipBoard = code
                            Task { await viewModel.reloadExplore() }
                        }
                    }

                case .gofile:
                    let tabs = [("hot", "推荐"), ("12h", "12h"), ("24h", "24h"), ("3d", "3天"), ("newest", "最新")]
                    ForEach(tabs, id: \.0) { code, title in
                        filterChip(title: title, selected: viewModel.gofileTab == code, tint: TriPickSource.gofile.badgeColor) {
                            viewModel.gofileTab = code
                            Task { await viewModel.reloadExplore() }
                        }
                    }

                case .linkex:
                    let sorts = [("popular_24h", "24小时榜"), ("popular_3d", "3天榜"), ("popular_7d", "7天榜"), ("newest", "最新收录")]
                    ForEach(sorts, id: \.0) { code, title in
                        filterChip(title: title, selected: viewModel.linkexSort == code, tint: TriPickSource.linkex.badgeColor) {
                            viewModel.linkexSort = code
                            Task { await viewModel.reloadExplore() }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func filterChip(title: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.65))
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(selected ? tint.opacity(0.28) : Color.white.opacity(0.06), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(selected ? tint.opacity(0.75) : Color.white.opacity(0.08), lineWidth: 0.7)
                )
        }
        .buttonStyle(.plain)
    }

    private var cardsGrid: some View {
        let list = viewModel.visibleExploreItems
        return VStack(spacing: 14) {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(list) { item in
                    let heroID = "explore-\(item.id)"
                    TriPickCardView(
                        item: item,
                        heroSourceID: heroID,
                        heroNamespace: heroNamespace
                    ) {
                        viewModel.openExploreCard(item, heroSourceID: heroID)
                    }
                    .task {
                        await viewModel.loadMoreExploreIfNeeded(currentItem: item)
                    }
                }
            }
            .padding(.horizontal, 12)

            if viewModel.isLoading {
                ProgressView("正在加载更多…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else if viewModel.hasMore {
                Button {
                    Task { await viewModel.loadMoreExplore() }
                } label: {
                    Text("加载更多")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(.white.opacity(0.08), in: Capsule())
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                Color.white.opacity(0.06)
                    .aspectRatio(0.62, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        ProgressView()
                            .tint(.white.opacity(0.35))
                    )
            }
        }
        .padding(.horizontal, 12)
    }

    private func errorBanner(_ msg: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.wifi")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.accentColor)
            Text("未能连接飞牛 TriPick")
                .font(.headline)
            Text(msg)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            HStack(spacing: 12) {
                Button("重试") {
                    Task { await viewModel.reloadExplore() }
                }
                .buttonStyle(.borderedProminent)

                Button("前往设置") {
                    viewModel.selectedTab = .settings
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.top, 52)
    }
}
