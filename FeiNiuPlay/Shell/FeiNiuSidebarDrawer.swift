import SwiftUI

struct FeiNiuSidebarDrawer: View {
    @Binding var activeMode: FeiNiuAppMode
    @Binding var isOpen: Bool
    @ObservedObject var galleryStore: GalleryLibraryStore
    @ObservedObject var nasViewModel: AppViewModel
    @ObservedObject var triPickViewModel: TriPickViewModel
    @ObservedObject var reelDeckViewModel: ReelDeckViewModel

    let onSelectVideoMode: (FeiNiuAppMode) -> Void
    let onSelectGallerySource: (GalleryPluginSource) -> Void
    let onAddSource: () -> Void
    let onEditSource: (GalleryPluginSource) -> Void
    let onAddVideoServer: () -> Void
    let onEditVideoServer: (VideoSourceKind, VideoServerProfile) -> Void
    let onOpenRecent: (GalleryReadingProgress) -> Void

    @State private var thumbBytesText: String = "0 MB"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 9, height: 9)
                        .shadow(color: .blue.opacity(0.6), radius: 5)
                    Text("NASPlay")
                        .font(.headline.bold())
                        .foregroundStyle(.primary)
                }
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                        isOpen = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(.primary.opacity(0.08), in: Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Video Modules (Multi-instance, just like gallery plugins!)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("刷视频")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("+ 添加") {
                                onAddVideoServer()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                        }
                        .padding(.horizontal, 6)

                        ForEach(nasViewModel.serverProfiles) { prof in
                            serverRow(
                                kind: .tiktoknas,
                                profile: prof,
                                subtitlePrefix: "NAS片库",
                                isSelected: activeMode == .tiktoknas && nasViewModel.activeProfileID == prof.id,
                                canDelete: nasViewModel.serverProfiles.count > 1,
                                onSelect: {
                                    Task { await nasViewModel.selectServerProfile(prof) }
                                    onSelectVideoMode(.tiktoknas)
                                },
                                onDelete: {
                                    Task { await nasViewModel.deleteServerProfile(prof) }
                                }
                            )
                        }

                        ForEach(triPickViewModel.serverProfiles) { prof in
                            serverRow(
                                kind: .tripick,
                                profile: prof,
                                subtitlePrefix: "TriPick",
                                isSelected: activeMode == .tripick && triPickViewModel.activeProfileID == prof.id,
                                canDelete: triPickViewModel.serverProfiles.count > 1,
                                onSelect: {
                                    Task { await triPickViewModel.selectServerProfile(prof) }
                                    onSelectVideoMode(.tripick)
                                },
                                onDelete: {
                                    Task { await triPickViewModel.deleteServerProfile(prof) }
                                }
                            )
                        }

                        ForEach(reelDeckViewModel.serverProfiles) { prof in
                            serverRow(
                                kind: .reeldeck,
                                profile: prof,
                                subtitlePrefix: "ReelDeck",
                                isSelected: activeMode == .reeldeck && reelDeckViewModel.activeProfileID == prof.id,
                                canDelete: reelDeckViewModel.serverProfiles.count > 1,
                                onSelect: {
                                    Task { await reelDeckViewModel.selectServerProfile(prof) }
                                    onSelectVideoMode(.reeldeck)
                                },
                                onDelete: {
                                    Task { await reelDeckViewModel.deleteServerProfile(prof) }
                                }
                            )
                        }
                    }

                    // Image / Comic Modules
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("本地图库 / 漫画插件")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("+ 添加") {
                                onAddSource()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                        }
                        .padding(.horizontal, 6)

                        ForEach(galleryStore.sources) { src in
                            let isSelected = activeMode == .gallery && galleryStore.activeSource?.id == src.id
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                    isOpen = false
                                }
                                onSelectGallerySource(src)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: src.kind == .komga ? "books.vertical.fill" : "photo.stack.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(isSelected ? .blue : .secondary)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(src.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(src.normalizedBaseURL)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 9)
                                .background(
                                    isSelected ? Color.blue.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(isSelected ? Color.blue.opacity(0.28) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("编辑连接 / 凭证") { onEditSource(src) }
                                if !src.isBuiltIn {
                                    Button("删除插件", role: .destructive) { galleryStore.deleteSource(src) }
                                }
                            }
                        }
                    }

                    // Recent reading progress
                    if !galleryStore.sortedRecentProgress.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("最近阅读（点按直连续看）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)

                            ForEach(galleryStore.sortedRecentProgress.prefix(5)) { p in
                                Button {
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                        isOpen = false
                                    }
                                    onOpenRecent(p)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(p.authorName) · \(p.volumeName)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(p.sourceName) · 第 \(p.imageIndex + 1) 张")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(12)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                LaunchDefaultPickerMenu(galleryStore: galleryStore)

                HStack {
                    Button {
                        GalleryImagePipeline.shared.clearThumbCache()
                        thumbBytesText = "0 MB"
                        galleryStore.showToast("已清理封面缩略图缓存")
                    } label: {
                        Label("清封面缓存 (\(thumbBytesText))", systemImage: "trash.slash")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("v2.5.1")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
        .frame(width: 276)
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle().fill(.primary.opacity(0.1)).frame(width: 0.5)
        }
        .onAppear {
            let bytes = GalleryImagePipeline.shared.thumbDiskUsageBytes()
            thumbBytesText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    private func serverRow(
        kind: VideoSourceKind,
        profile: VideoServerProfile,
        subtitlePrefix: String,
        isSelected: Bool,
        canDelete: Bool,
        onSelect: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        let icon: String = {
            switch kind {
            case .tiktoknas: return FeiNiuAppMode.tiktoknas.icon
            case .tripick: return FeiNiuAppMode.tripick.icon
            case .reeldeck: return FeiNiuAppMode.reeldeck.icon
            }
        }()
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                isOpen = false
            }
            onSelect()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? .blue : .secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(subtitlePrefix) · \(profile.baseURL)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                isSelected ? Color.blue.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? Color.blue.opacity(0.28) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("编辑名称 / 地址") {
                onEditVideoServer(kind, profile)
            }
            if canDelete {
                Button("删除该源", role: .destructive) {
                    onDelete()
                }
            }
        }
    }
}
