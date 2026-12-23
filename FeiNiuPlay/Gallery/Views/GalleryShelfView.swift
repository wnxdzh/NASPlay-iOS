import SwiftUI

struct GalleryShelfView: View {
    @ObservedObject var store: GalleryLibraryStore
    @Binding var isInDetail: Bool
    let onOpenSidebar: () -> Void
    let onOpenQuickSwitch: () -> Void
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
                .navigationTitle(store.activeSource?.name ?? "本地图库")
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
        VStack(spacing: 18) {
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.blue)

            VStack(spacing: 6) {
                Text("未选择媒体来源")
                    .font(.headline.bold())
                Text("启动时不自动连接 NAS，从右侧边左滑或点下方按钮打开便捷切换。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onOpenQuickSwitch()
            } label: {
                Label("打开便捷切换", systemImage: "rectangle.stack.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GalleryAmbientBackdrop(url: nil, authHeaders: [:])
        }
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
