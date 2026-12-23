import SwiftUI

struct ReelDeckRootView: View {
    let onOpenSidebar: () -> Void
    @EnvironmentObject private var viewModel: ReelDeckViewModel
    @State private var showSettings = false
    @State private var draftURL = ""
    @Namespace private var heroNamespace

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                backgroundBackdrop

                if viewModel.isLoading && viewModel.authors.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                        Text("正在连接 ReelDeck 影库…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                        Text(viewModel.baseURL)
                            .font(.caption.monospaced())
                            .foregroundStyle(.white.opacity(0.45))
                    }
                } else if let err = viewModel.errorMessage, viewModel.authors.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "play.square.stack")
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(Color.accentColor)
                        Text("未能连接 ReelDeck")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)

                        HStack(spacing: 12) {
                            Button {
                                Task { await viewModel.reloadLibrary() }
                            } label: {
                                Label("重新连接", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .background(Color.accentColor, in: Capsule())
                                    .foregroundStyle(.white)
                            }

                            Button {
                                draftURL = viewModel.baseURL
                                showSettings = true
                            } label: {
                                Label("配置地址", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .background(.white.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if viewModel.libraries.count > 1 {
                                libraryFilterStrip
                            }

                            LazyVGrid(columns: twoColumns, spacing: 14) {
                                ForEach(viewModel.filteredAuthors) { author in
                                    NavigationLink(value: author) {
                                        authorCard(author)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 32)
                        }
                        .padding(.top, 8)
                    }
                    .refreshable {
                        await viewModel.reloadLibrary()
                    }
                }
            }
            .navigationTitle("ReelDeck")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onOpenSidebar) {
                        Image(systemName: "line.3.horizontal")
                            .font(.body.weight(.semibold))
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        ForEach(viewModel.serverProfiles) { prof in
                            Button {
                                Task { await viewModel.selectServerProfile(prof) }
                            } label: {
                                HStack {
                                    Text(prof.name)
                                    if prof.id == viewModel.activeProfileID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            draftURL = viewModel.baseURL
                            showSettings = true
                        } label: {
                            Label("管理 / 添加服务器", systemImage: "plus.circle")
                        }
                    } label: {
                        Image(systemName: "server.rack")
                    }

                    Button {
                        Task { await viewModel.rescanLibrary() }
                    } label: {
                        if viewModel.isRescanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }

                    Button {
                        draftURL = viewModel.baseURL
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .navigationDestination(for: ReelDeckAuthor.self) { author in
                ReelDeckAuthorDetailView(author: author, heroNamespace: heroNamespace)
            }
        }
        .preferredColorScheme(.dark)
        .overlay(alignment: .top) {
            if let toast = viewModel.toastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.6))
                    .padding(.top, 58)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .fullScreenCover(item: $viewModel.activeSession) { session in
            ReelDeckPlayerView(session: session)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
        .task {
            await viewModel.initialLoadIfNeeded()
        }
    }

    private var backgroundBackdrop: some View {
        GalleryAmbientBackdrop(
            url: ReelDeckFormatters.resolveURL(baseURL: viewModel.baseURL, path: viewModel.filteredAuthors.first?.coverUrl),
            authHeaders: [:]
        )
        .ignoresSafeArea()
    }

    private var libraryFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "全部 (\(viewModel.authors.count))", id: nil)
                ForEach(viewModel.libraries) { lib in
                    filterPill(title: "\(lib.name) (\(lib.authorCount ?? 0))", id: lib.id)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func filterPill(title: String, id: String?) -> some View {
        let active = viewModel.selectedLibraryId == id
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                viewModel.selectedLibraryId = id
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .white.opacity(0.72))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(active ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
        }
    }

    private func authorCard(_ author: ReelDeckAuthor) -> some View {
        let coverURL = ReelDeckFormatters.resolveURL(baseURL: viewModel.baseURL, path: author.coverUrl)
        let hasProgress = viewModel.latestProgress(for: author) != nil

        return VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(0.78, contentMode: .fit)
                .overlay {
                    GalleryThumbView(url: coverURL, authHeaders: [:], aspectRatio: 0.78)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if hasProgress {
                        Text("可续看")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.88), in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let latest = author.latestDate {
                        Text(latest)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.7)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(author.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(author.flatVideos?.count ?? author.videoCount ?? 0) 个视频")
                    if let lib = author.libraryName {
                        Text("· \(lib)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                VideoServerProfilesSection(
                    title: "已保存的 ReelDeck 服务器",
                    placeholderURL: ReelDeckDefaults.defaultBaseURL,
                    profiles: viewModel.serverProfiles,
                    activeID: viewModel.activeProfileID,
                    onSelect: { prof in
                        Task { await viewModel.selectServerProfile(prof) }
                    },
                    onUpsert: { prof in
                        Task { await viewModel.upsertServerProfile(prof) }
                    },
                    onDelete: { prof in
                        Task { await viewModel.deleteServerProfile(prof) }
                    }
                )

                Section("当前服务地址") {
                    TextField("http://192.168.1.100:3000", text: $draftURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("保存并连接") {
                        showSettings = false
                        Task { await viewModel.updateServerURL(draftURL) }
                    }
                    .fontWeight(.semibold)
                }

                Section {
                    Button {
                        showSettings = false
                        Task { await viewModel.rescanLibrary() }
                    } label: {
                        Label("重新扫描 NAS 视频目录", systemImage: "arrow.clockwise")
                    }
                } footer: {
                    Text("默认示例地址为 http://192.168.1.100:3000，请填入你局域网内 ReelDeck 容器的实际 IP 与端口。")
                }
            }
            .navigationTitle("ReelDeck 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showSettings = false }
                }
            }
        }
    }
}
