import SwiftUI

/// Ultra-slim translucent right-edge handle positioned at natural right-thumb height.
/// Tap to summon the Bottom Quick-Switch Sheet (leaving right-edge inward swipes free for global edge-back).
struct RightEdgeSwitchHandle: View {
    let dimmed: Bool
    let onTrigger: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .fill(Color.white.opacity(dimmed ? 0.24 : 0.45))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(dimmed ? 0.25 : 0.58), lineWidth: 0.6)
                )
                .frame(width: 5, height: 52)
                .shadow(color: .black.opacity(0.25), radius: 4, x: -1, y: 0)
                .padding(.trailing, 3)
        }
        .frame(width: 28, height: 84)
        .contentShape(Rectangle())
        .onTapGesture {
            trigger()
        }
    }

    private func trigger() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTrigger()
    }
}

/// Thumb-friendly half-screen liquid glass bottom sheet for 1-second switching
/// between Video modules (`NAS片库`, `TriPick`) and Image/Comic plugins (`本地画廊`, `Komga`).
struct QuickSwitchBottomSheet: View {
    @Environment(\.dismiss) private var dismiss

    let activeMode: FeiNiuAppMode
    let previousMode: FeiNiuAppMode?
    @ObservedObject var galleryStore: GalleryLibraryStore

    let onSelectVideoMode: (FeiNiuAppMode) -> Void
    let onSelectGallerySource: (GalleryPluginSource) -> Void
    let onOpenFullSidebar: () -> Void
    let onAddSource: () -> Void

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("快捷切换")
                        .font(.headline.bold())
                    Spacer()
                    if let prev = previousMode, prev != activeMode {
                        Button {
                            dismiss()
                            onSelectVideoMode(prev)
                        } label: {
                            Label("切回 \(prev.title)", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Color.blue.opacity(0.16), in: Capsule())
                        }
                    }
                }
                .padding(.top, 4)

                // Row 1: Video Modules
                VStack(alignment: .leading, spacing: 8) {
                    Text("刷视频")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        videoTile(mode: .tiktoknas, subtitle: "NAS 本地短视频")
                        videoTile(mode: .tripick, subtitle: "瀑布流与缓存")
                    }
                    videoTile(mode: .reeldeck, subtitle: "作者影库 · 批量管理 · 续看")
                }

                // Row 2: Local Gallery / Comic Plugins
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("本地图库 / 漫画")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("+ 添加插件") {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onAddSource()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    }

                    LazyVGrid(columns: twoColumns, spacing: 10) {
                        ForEach(galleryStore.sources) { src in
                            let isSelected = activeMode == .gallery && galleryStore.activeSource?.id == src.id
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                dismiss()
                                onSelectGallerySource(src)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: src.kind == .komga ? "books.vertical.fill" : "photo.stack.fill")
                                        .font(.body)
                                        .foregroundStyle(isSelected ? .white : .blue)
                                        .frame(width: 32, height: 32)
                                        .background(
                                            isSelected ? Color.blue : Color.blue.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 9)
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(src.name)
                                            .font(.caption.bold())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(src.kind == .komga ? "Komga" : "本地画廊")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(
                                    isSelected ? Color.blue.opacity(0.14) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 14)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(isSelected ? Color.blue.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Footer: Jump to full left sidebar
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        onOpenFullSidebar()
                    }
                } label: {
                    HStack {
                        Label("打开完整左侧栏（最近阅读 / 编辑插件 / 清理缓存）", systemImage: "sidebar.left")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func videoTile(mode: FeiNiuAppMode, subtitle: String) -> some View {
        let isSelected = activeMode == mode
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
            onSelectVideoMode(mode)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.icon)
                    .font(.title3)
                    .foregroundStyle(isSelected ? .white : .blue)
                    .frame(width: 36, height: 36)
                    .background(
                        isSelected ? Color.blue : Color.blue.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(11)
            .background(
                isSelected ? Color.blue.opacity(0.14) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 15)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15)
                    .stroke(isSelected ? Color.blue.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
