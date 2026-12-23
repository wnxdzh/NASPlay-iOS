import SwiftUI

enum LibrarySegment: String, CaseIterable, Identifiable {
    case favorites = "我的收藏"
    case history = "观看足迹"

    var id: String { rawValue }
}

struct LibraryGridView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    @State private var segment: LibrarySegment = .favorites
    @State private var filterText: String = ""

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var filteredFavorites: [VideoItem] {
        let items = viewModel.favoriteVideosList
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.folderName.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredHistory: [(video: VideoItem, history: PlayHistoryItem)] {
        let items = viewModel.historyVideosList
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.video.title.localizedCaseInsensitiveContains(q) ||
            $0.video.folderName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("分类", selection: $segment) {
                        ForEach(LibrarySegment.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if segment == .favorites {
                        favoritesSection
                    } else {
                        historySection
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.06).ignoresSafeArea())
            .navigationTitle("典藏与足迹")
            .searchable(text: $filterText, prompt: "搜索标题或目录")
            .refreshable {
                await viewModel.reloadLibrary(reshuffle: false)
            }
        }
    }

    @ViewBuilder
    private var favoritesSection: some View {
        if filteredFavorites.isEmpty {
            ContentUnavailableView(
                filterText.isEmpty ? "还没有收藏的视频" : "未找到匹配的收藏",
                systemImage: "heart.rectangle",
                description: Text("在「视界」双击视频画面中央或点击心形图标即可收入典藏。")
            )
            .padding(.top, 56)
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(filteredFavorites) { video in
                    VideoPosterCard(
                        video: video,
                        baseURL: viewModel.baseURL,
                        progressRatio: nil,
                        subtitle: video.folderName
                    ) {
                        viewModel.jumpToVideoInFeed(video, onlyFavorites: true)
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            Task { await viewModel.toggleFavorite(for: video) }
                        } label: {
                            Label("取消收藏", systemImage: "heart.slash")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var historySection: some View {
        if filteredHistory.isEmpty {
            ContentUnavailableView(
                filterText.isEmpty ? "暂无观看记录" : "未找到匹配的足迹",
                systemImage: "clock.arrow.circlepath",
                description: Text("播放视频时会自动记录进度，下次点开即可无缝续播。")
            )
            .padding(.top, 56)
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(filteredHistory, id: \.history.id) { entry in
                    let dur = Double(entry.video.duration ?? 0)
                    let ratio: Double? = dur > 0 ? min(1.0, Double(entry.history.progress) / dur) : nil
                    VideoPosterCard(
                        video: entry.video,
                        baseURL: viewModel.baseURL,
                        progressRatio: ratio,
                        subtitle: "观看至 \(NASFormatters.formatDuration(Double(entry.history.progress)))"
                    ) {
                        viewModel.jumpToVideoInFeed(entry.video, onlyFavorites: false)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

private struct VideoPosterCard: View {
    let video: VideoItem
    let baseURL: String
    let progressRatio: Double?
    let subtitle: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                NASCoverImage(url: video.coverURL(baseURL: baseURL), contentMode: .fill)
                    .frame(height: 236)
                    .frame(maxWidth: .infinity)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.84)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(video.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                        Spacer()
                        Text(video.formattedDuration)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.88))
                    }

                    if let progressRatio {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.22))
                                Capsule()
                                    .fill(Color.accentColor)
                                    .frame(width: geo.size.width * CGFloat(progressRatio))
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}
