import SwiftUI

struct FeiNiuSidebarDrawer: View {
    @Binding var activeMode: FeiNiuAppMode
    @Binding var isOpen: Bool
    @ObservedObject var galleryStore: GalleryLibraryStore

    let onSelectVideoMode: (FeiNiuAppMode) -> Void
    let onSelectGallerySource: (GalleryPluginSource) -> Void
    let onGoGalleryHome: () -> Void
    let onAddSource: () -> Void
    let onEditSource: (GalleryPluginSource) -> Void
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
                    // Video Modules
                    VStack(alignment: .leading, spacing: 6) {
                        Text("刷视频")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)

                        videoRow(mode: .tiktoknas, subtitle: "NAS 本地短视频")
                        videoRow(mode: .tripick, subtitle: "瀑布流与缓存")
                        videoRow(mode: .reeldeck, subtitle: "作者影库与续看")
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

                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                                isOpen = false
                            }
                            onGoGalleryHome()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.grid.2x2.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(activeMode == .gallery && galleryStore.activeSource == nil ? .blue : .secondary)
                                    .frame(width: 24)
                                Text("聚合首页")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(
                                activeMode == .gallery && galleryStore.activeSource == nil ? Color.blue.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                        }
                        .buttonStyle(.plain)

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
                Text("v2.0")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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

    private func videoRow(mode: FeiNiuAppMode, subtitle: String) -> some View {
        let isSelected = activeMode == mode
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                isOpen = false
            }
            onSelectVideoMode(mode)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.icon)
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? .blue : .secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
    }
}
