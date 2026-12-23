import SwiftUI

enum TriPickLibrarySegment: String, CaseIterable, Identifiable {
    case favorites = "我的收藏"
    case history = "最近浏览"

    var id: String { rawValue }
}

private struct LibraryScrollMetrics: Equatable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let containerHeight: CGFloat
}

struct FavoritesHistoryView: View {
    let heroNamespace: Namespace.ID
    @EnvironmentObject private var viewModel: TriPickViewModel

    @State private var segment: TriPickLibrarySegment = .favorites
    @State private var filterText = ""

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var filteredFavorites: [TriPickItem] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return viewModel.favorites }
        return viewModel.favorites.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(q) ||
            ($0.account ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredHistory: [TriPickItem] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return viewModel.history }
        return viewModel.history.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(q) ||
            ($0.account ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("分类", selection: $segment) {
                        ForEach(TriPickLibrarySegment.allCases) { seg in
                            Text(seg.rawValue).tag(seg)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)

                    if segment == .favorites {
                        favoritesGrid
                    } else {
                        historyList
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
            .navigationTitle("典藏与足迹")
            .onScrollGeometryChange(for: LibraryScrollMetrics.self) { geo in
                LibraryScrollMetrics(
                    offsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    containerHeight: geo.containerSize.height
                )
            } action: { oldVal, newVal in
                viewModel.handleScrollChange(
                    oldOffset: oldVal.offsetY,
                    newOffset: newVal.offsetY,
                    contentHeight: newVal.contentHeight,
                    containerHeight: newVal.containerHeight
                )
            }
            .searchable(text: $filterText, prompt: "搜索标题或作者")
            .toolbar {
                if segment == .history && !viewModel.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空", role: .destructive) {
                            viewModel.clearHistory()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var favoritesGrid: some View {
        if filteredFavorites.isEmpty {
            ContentUnavailableView(
                filterText.isEmpty ? "还没有收藏" : "未找到匹配的收藏",
                systemImage: "heart.rectangle",
                description: Text("在卡片或全屏播放页点 ♥ 即可收藏。")
            )
            .padding(.top, 48)
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(filteredFavorites) { item in
                    let heroID = "fav-\(item.id)"
                    TriPickCardView(
                        item: item,
                        heroSourceID: heroID,
                        heroNamespace: heroNamespace
                    ) {
                        viewModel.openCard(item, in: filteredFavorites, heroSourceID: heroID, playlistSource: .favorites)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if filteredHistory.isEmpty {
            ContentUnavailableView(
                filterText.isEmpty ? "暂无浏览足迹" : "未找到匹配的浏览记录",
                systemImage: "clock.arrow.circlepath",
                description: Text("点开任意卡片播放或查看详情后将记录在此处。")
            )
            .padding(.top, 48)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(filteredHistory) { item in
                    let heroID = "hist-\(item.id)"
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.openCard(item, in: filteredHistory, heroSourceID: heroID)
                    } label: {
                        HStack(spacing: 12) {
                            TriPickCoverImage(
                                url: item.coverURL(baseURL: viewModel.baseURL, highRes: false),
                                fallbackLabel: item.sourceEnum.displayName,
                                contentMode: .fill
                            )
                            .frame(width: 72, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text(item.sourceEnum.displayName)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(item.sourceEnum.badgeColor)
                                    let rel = TriPickFormatters.relativeTimeString(fromUnix: item.viewedAt)
                                    if !rel.isEmpty {
                                        Text("· \(rel)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.white.opacity(0.35))
                        }
                        .padding(10)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .matchedTransitionSource(id: heroID, in: heroNamespace)
                }
            }
            .padding(.horizontal, 14)
        }
    }
}
