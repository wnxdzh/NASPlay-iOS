import SwiftUI

struct ReelDeckAuthorDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var viewModel: ReelDeckViewModel

    let author: ReelDeckAuthor
    let heroNamespace: Namespace.ID

    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showDeleteConfirm = false
    @State private var isDeleting = false
    @State private var onlyFavorites = false

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    private var liveAuthor: ReelDeckAuthor {
        viewModel.authors.first(where: { $0.id == author.id }) ?? author
    }

    private var videos: [ReelDeckVideo] {
        let all = viewModel.sortedVideos(for: liveAuthor)
        if onlyFavorites {
            return all.filter { viewModel.favoriteIDs.contains($0.id) }
        }
        return all
    }

    private var favoriteCountForAuthor: Int {
        viewModel.sortedVideos(for: liveAuthor).filter { viewModel.favoriteIDs.contains($0.id) }.count
    }

    private var resumeInfo: (video: ReelDeckVideo, progress: ReelDeckProgressItem)? {
        viewModel.latestProgress(for: liveAuthor)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            GalleryAmbientBackdrop(
                url: ReelDeckFormatters.resolveURL(baseURL: viewModel.baseURL, path: liveAuthor.coverUrl),
                authHeaders: [:]
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heroHeader
                        .padding(.horizontal, 14)

                    if videos.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "film.slash")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("该作者暂无视频")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                    } else {
                        LazyVGrid(columns: twoColumns, spacing: 12) {
                            ForEach(videos) { video in
                                videoCard(video)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, isSelecting ? 100 : 32)
                    }
                }
                .padding(.top, 10)
            }

            if isSelecting {
                batchActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(liveAuthor.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isSelecting {
                    Button(selectedIDs.count == videos.count ? "全不选" : "全选") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if selectedIDs.count == videos.count {
                            selectedIDs.removeAll()
                        } else {
                            selectedIDs = Set(videos.map(\.id))
                        }
                    }
                    .font(.caption.weight(.semibold))

                    Button("完成") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            isSelecting = false
                            selectedIDs.removeAll()
                        }
                    }
                    .fontWeight(.semibold)
                } else {
                    Button("多选") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            isSelecting = true
                            selectedIDs.removeAll()
                        }
                    }
                }
            }
        }
        .rightEdgeSwipeBack(isEnabled: !isSelecting, idleHint: "左滑返回", releaseHint: "松手返回") {
            dismiss()
        }
        .alert("确认删除所选的 \(selectedIDs.count) 个视频？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                Task { await performBatchDelete() }
            }
        } message: {
            Text("删除后将从 NAS 硬盘永久移除，无法恢复。")
        }
    }

    private var heroHeader: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Color.clear
                    .frame(width: 92, height: 118)
                    .overlay {
                        GalleryThumbView(
                            url: ReelDeckFormatters.resolveURL(baseURL: viewModel.baseURL, path: liveAuthor.coverUrl),
                            authHeaders: [:],
                            aspectRatio: 92.0 / 118.0
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.18), lineWidth: 0.8))

                VStack(alignment: .leading, spacing: 6) {
                    Text(liveAuthor.name)
                        .font(.title3.bold())
                        .lineLimit(2)

                    Text("\(videos.count) 个视频 · 按最新日期排序")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let lib = liveAuthor.libraryName {
                        HStack(spacing: 8) {
                            Text(lib)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.white.opacity(0.12), in: Capsule())

                            if favoriteCountForAuthor > 0 {
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                        onlyFavorites.toggle()
                                    }
                                } label: {
                                    Label(
                                        onlyFavorites ? "全部视频" : "收藏 (\(favoriteCountForAuthor))",
                                        systemImage: "heart.fill"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(onlyFavorites ? .white : .pink)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(onlyFavorites ? Color.pink : Color.pink.opacity(0.16), in: Capsule())
                                }
                            }
                        }
                    }
                }

                Spacer()
            }

            // Dual Action Row: Direct Play (from newest) + Resume Watching
            HStack(spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.startPlayingAuthor(liveAuthor, resume: false)
                } label: {
                    Label("直接播放", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
                .disabled(videos.isEmpty)

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.startPlayingAuthor(liveAuthor, resume: true)
                } label: {
                    VStack(spacing: 1) {
                        Label("继续观看", systemImage: "play.arrow.trianglehead.clockwise")
                            .font(.subheadline.weight(.semibold))
                        if let info = resumeInfo {
                            Text(ReelDeckFormatters.formatDuration(info.progress.time))
                                .font(.system(size: 10, design: .monospaced))
                                .opacity(0.78)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, resumeInfo == nil ? 11 : 6)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
                }
                .disabled(videos.isEmpty)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func videoCard(_ video: ReelDeckVideo) -> some View {
        let thumbURL = ReelDeckFormatters.resolveURL(baseURL: viewModel.baseURL, path: video.posterUrl)
        let isSelected = selectedIDs.contains(video.id)
        let isFav = viewModel.favoriteIDs.contains(video.id)
        let progress = viewModel.progressMap[video.id]

        return Button {
            if isSelecting {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if isSelected { selectedIDs.remove(video.id) } else { selectedIDs.insert(video.id) }
            } else {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.startPlayingVideo(video, in: liveAuthor)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(0.75, contentMode: .fit)
                    .overlay {
                        GalleryThumbView(url: thumbURL, authHeaders: [:], aspectRatio: 0.75)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(isSelected ? Color.accentColor : .white.opacity(0.85))
                                .shadow(color: .black.opacity(0.5), radius: 3)
                                .padding(8)
                        } else if isFav {
                            Image(systemName: "heart.fill")
                                .font(.caption)
                                .foregroundStyle(.pink)
                                .padding(6)
                                .background(.black.opacity(0.5), in: Circle())
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let date = video.dateLabel {
                            Text(date)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.6), in: Capsule())
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let p = progress, let d = p.duration, d > 0 {
                            GeometryReader { g in
                                Rectangle()
                                    .fill(Color.accentColor)
                                    .frame(width: g.size.width * min(1, max(0, p.time / d)), height: 3)
                            }
                            .frame(height: 3)
                            .clipShape(Capsule())
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : .white.opacity(0.12), lineWidth: isSelected ? 2 : 0.6)
                    )

                Text(video.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.42).onEnded { _ in
                guard !isSelecting else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    isSelecting = true
                    selectedIDs = [video.id]
                }
            }
        )
    }

    private var batchActionBar: some View {
        HStack(spacing: 12) {
            Text("已选 \(selectedIDs.count) 项")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            Button {
                showDeleteConfirm = true
            } label: {
                if isDeleting {
                    ProgressView().tint(.white)
                } else {
                    Label("删除所选", systemImage: "trash.fill")
                        .font(.subheadline.weight(.bold))
                }
            }
            .disabled(selectedIDs.isEmpty || isDeleting)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(selectedIDs.isEmpty ? Color.gray.opacity(0.5) : Color.red, in: Capsule())
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func performBatchDelete() async {
        guard !selectedIDs.isEmpty else { return }
        isDeleting = true
        let deleted = await viewModel.deleteVideos(ids: Array(selectedIDs))
        isDeleting = false
        for id in deleted {
            selectedIDs.remove(id)
        }
        if selectedIDs.isEmpty {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                isSelecting = false
            }
        }
    }
}
