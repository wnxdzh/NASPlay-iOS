import SwiftUI

struct GalleryShelfView: View {
    @ObservedObject var store: GalleryLibraryStore
    @Binding var isInDetail: Bool
    let onOpenSidebar: () -> Void
    let onSelectVideoMode: (FeiNiuAppMode) -> Void
    let onAddSource: () -> Void
    let onEditSource: (GalleryPluginSource) -> Void

    @State private var sortByName = false
    @State private var navBarHidden = false
    @State private var lastOffsetY: CGFloat = 0
    @State private var readerLaunch: GalleryReaderLaunchContext?

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    private var displayedAuthors: [GalleryAuthor] {
        if sortByName {
            return store.authors.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return store.authors
    }

    var body: some View {
        NavigationStack {
            contentBody
                .navigationTitle(store.activeSource?.name ?? "本地媒体中心")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(navBarHidden ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onOpenSidebar) {
                            Image(systemName: "line.3.horizontal")
                                .font(.body.weight(.semibold))
                        }
                    }

                    if store.activeSource != nil {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button(sortByName ? "名称 A-Z" : "最新更新") {
                                sortByName.toggle()
                            }
                            .font(.caption.weight(.semibold))

                            Button {
                                Task { await store.rescanActiveSource() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                }
        }
        .onChange(of: store.activeSource?.id) { _, _ in
            navBarHidden = false
        }
        .fullScreenCover(item: $readerLaunch) { ctx in
            GalleryReaderView(store: store, context: ctx)
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if let active = store.activeSource {
            Group {
                if store.isLoading {
                    ProgressView("正在连接 \(active.name)...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = store.errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "externaldrive.badge.xmark")
                            .font(.system(size: 42))
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        HStack(spacing: 12) {
                            Button("编辑凭证/地址") { onEditSource(active) }
                                .buttonStyle(.bordered)
                            Button("重试连接") {
                                Task { await store.selectSource(active) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.authors.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 42))
                            .foregroundStyle(.blue)
                        Text("尚未扫描文库，点击右上角 ↻ 开始扫描")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("立即扫描文库") {
                            Task { await store.rescanActiveSource() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: twoColumns, spacing: 12) {
                            ForEach(displayedAuthors) { author in
                                authorCard(source: active, author: author)
                            }
                        }
                        .padding(12)
                    }
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, newY in
                        let delta = newY - lastOffsetY
                        if newY <= 8 {
                            if navBarHidden {
                                withAnimation(.easeInOut(duration: 0.18)) { navBarHidden = false }
                            }
                            lastOffsetY = newY
                        } else if delta > 24 {
                            if !navBarHidden {
                                withAnimation(.easeInOut(duration: 0.18)) { navBarHidden = true }
                            }
                            lastOffsetY = newY
                        } else if delta < -24 {
                            if navBarHidden {
                                withAnimation(.easeInOut(duration: 0.18)) { navBarHidden = false }
                            }
                            lastOffsetY = newY
                        }
                    }
                }
            }
            .background {
                GalleryAmbientBackdrop(
                    url: displayedAuthors.first?.coverURL,
                    authHeaders: store.client.authHeaders(for: active)
                )
            }
        } else {
            idleHomeView
        }
    }

    private var idleHomeView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("视频与图库聚合中心")
                        .font(.title3.bold())
                    Text("启动时不自动请求 NAS，点击下方或左滑侧边栏按需切换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)

                Text("刷视频")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    videoQuickCard(mode: .tiktoknas, subtitle: "飞牛本地短视频")
                    videoQuickCard(mode: .tripick, subtitle: "瀑布流与缓存")
                }
                videoQuickCard(mode: .reeldeck, subtitle: "作者影库 · 批量删除 · 续看")

                Text("本地图库 / 漫画")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)

                ForEach(store.sources) { src in
                    Button {
                        Task { await store.selectSource(src) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: src.kind == .komga ? "books.vertical.fill" : "photo.stack.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)
                                .frame(width: 38, height: 38)
                                .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(src.name)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                Text(src.normalizedBaseURL)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.35), lineWidth: 1))
                        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onAddSource) {
                    Label("添加新的本地图库 Docker 插件", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.35), lineWidth: 1))
                }
                .foregroundStyle(.blue)
            }
            .padding(14)
        }
        .background {
            GalleryAmbientBackdrop(url: nil, authHeaders: [:])
        }
    }

    private func videoQuickCard(mode: FeiNiuAppMode, subtitle: String) -> some View {
        Button {
            onSelectVideoMode(mode)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: mode.icon)
                    .font(.title2)
                    .foregroundStyle(.blue)
                Text(mode.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func authorCard(source: GalleryPluginSource, author: GalleryAuthor) -> some View {
        let authHeaders = store.client.authHeaders(for: source)
        let prog = store.progressFor(sourceId: source.id, authorId: author.id)

        return NavigationLink {
            GalleryAuthorDetailView(store: store, source: source, author: author, isInDetail: $isInDetail)
        } label: {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    GalleryThumbView(url: author.coverURL, authHeaders: authHeaders, aspectRatio: 3.0 / 4.0)
                    if let date = author.latestDate {
                        Text(date)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.56), in: Capsule())
                            .padding(7)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(author.name)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack {
                        Text("\(author.volumeCount) 卷")
                        Spacer()
                        Text("\(author.imageCount) 张")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Button {
                            Task { await quickLaunch(source: source, author: author, resume: false) }
                        } label: {
                            Text("从头看")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await quickLaunch(source: source, author: author, resume: true) }
                        } label: {
                            Text("续看")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(prog != nil ? .white : .secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    prog != nil ? Color.blue : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .opacity(prog != nil ? 1.0 : 0.6)
                    }
                }
                .padding(9)
                .background(.ultraThinMaterial)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.32), lineWidth: 1))
            .shadow(color: .black.opacity(0.07), radius: 7, y: 3)
        }
        .buttonStyle(.plain)
    }

    private func quickLaunch(source: GalleryPluginSource, author: GalleryAuthor, resume: Bool) async {
        do {
            let vols = try await store.client.fetchVolumes(source: source, author: author)
            guard let first = vols.first else {
                store.showToast("暂无可阅读内容")
                return
            }
            if resume, let prog = store.progressFor(sourceId: source.id, authorId: author.id),
               let target = vols.first(where: { $0.id == prog.volumeId }) {
                readerLaunch = GalleryReaderLaunchContext(
                    source: source,
                    author: author,
                    volumes: vols,
                    initialVolume: target,
                    initialIndex: prog.imageIndex
                )
            } else {
                readerLaunch = GalleryReaderLaunchContext(
                    source: source,
                    author: author,
                    volumes: vols,
                    initialVolume: first,
                    initialIndex: 0
                )
            }
        } catch {
            store.showToast(error.localizedDescription)
        }
    }
}
