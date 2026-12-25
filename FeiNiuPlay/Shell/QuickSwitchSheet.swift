import SwiftUI

/// Ultra-slim translucent right-edge handle positioned at natural right-thumb height.
/// Tap anywhere on it to open the Quick-Switch Sheet from any screen.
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
                        .fill(Color.white.opacity(dimmed ? 0.12 : 0.22))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(dimmed ? 0.18 : 0.30), lineWidth: 0.5)
                )
                .frame(width: 4, height: 48)
                .shadow(color: .black.opacity(0.18), radius: 3, x: -1, y: 0)
                .padding(.trailing, 3)
        }
        .frame(width: 30, height: 88)
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onTrigger()
        }
    }
}

/// Global overlay helper so full-screen covers (Reader / Players) can also trigger QuickSwitch cleanly
/// without blocking underlying UI buttons anywhere outside the 30x88 edge handle itself.
struct GlobalRightEdgeHandleOverlay: View {
    var dimmed: Bool = false
    let onTrigger: () -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .ignoresSafeArea()
            .overlay(alignment: .trailing) {
                RightEdgeSwitchHandle(dimmed: dimmed, onTrigger: onTrigger)
                    .offset(y: -28)
            }
    }
}

/// Thumb-friendly half-screen liquid glass bottom sheet for 1-second switching
/// across multi-server Video instances (`NAS片库`, `TriPick`, `ReelDeck`) and Image/Comic plugins.
struct QuickSwitchBottomSheet: View {
    @Environment(\.dismiss) private var dismiss

    let activeMode: FeiNiuAppMode
    let previousMode: FeiNiuAppMode?
    @ObservedObject var galleryStore: GalleryLibraryStore
    @ObservedObject var nasViewModel: AppViewModel
    @ObservedObject var triPickViewModel: TriPickViewModel
    @ObservedObject var reelDeckViewModel: ReelDeckViewModel

    let onSelectVideoMode: (FeiNiuAppMode) -> Void
    let onSelectGallerySource: (GalleryPluginSource) -> Void
    let onOpenFullSidebar: () -> Void
    let onAddSource: () -> Void
    let onAddVideoServer: () -> Void

    private let twoColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("快捷切换")
                        .font(.headline.bold())
                    Spacer()
                    LaunchDefaultPickerMenu(galleryStore: galleryStore)
                    if let prev = previousMode, prev != activeMode {
                        Button {
                            dismiss()
                            onSelectVideoMode(prev)
                        } label: {
                            Label("切回 \(prev.title)", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.blue.opacity(0.16), in: Capsule())
                        }
                    }
                }
                .padding(.top, 4)

                // Row 1: Video Servers (Multi-instance, just like gallery plugins!)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("刷视频（多源 / 多 NAS）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("+ 添加视频源") {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                onAddVideoServer()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    }

                    LazyVGrid(columns: twoColumns, spacing: 10) {
                        ForEach(nasViewModel.serverProfiles) { prof in
                            let selected = activeMode == .tiktoknas && nasViewModel.activeProfileID == prof.id
                            serverTile(
                                title: prof.name,
                                badge: "NAS片库",
                                urlText: prof.baseURL,
                                icon: FeiNiuAppMode.tiktoknas.icon,
                                isSelected: selected
                            ) {
                                Task { await nasViewModel.selectServerProfile(prof) }
                                onSelectVideoMode(.tiktoknas)
                            }
                        }

                        ForEach(triPickViewModel.serverProfiles) { prof in
                            let selected = activeMode == .tripick && triPickViewModel.activeProfileID == prof.id
                            serverTile(
                                title: prof.name,
                                badge: "TriPick",
                                urlText: prof.baseURL,
                                icon: FeiNiuAppMode.tripick.icon,
                                isSelected: selected
                            ) {
                                Task { await triPickViewModel.selectServerProfile(prof) }
                                onSelectVideoMode(.tripick)
                            }
                        }

                        ForEach(reelDeckViewModel.serverProfiles) { prof in
                            let selected = activeMode == .reeldeck && reelDeckViewModel.activeProfileID == prof.id
                            serverTile(
                                title: prof.name,
                                badge: "ReelDeck",
                                urlText: prof.baseURL,
                                icon: FeiNiuAppMode.reeldeck.icon,
                                isSelected: selected
                            ) {
                                Task { await reelDeckViewModel.selectServerProfile(prof) }
                                onSelectVideoMode(.reeldeck)
                            }
                        }
                    }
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
                        Label("打开完整左侧栏（管理所有源 / 最近阅读 / 清理缓存）", systemImage: "sidebar.left")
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

    private func serverTile(
        title: String,
        badge: String,
        urlText: String,
        icon: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.body)
                    .foregroundStyle(isSelected ? .white : .blue)
                    .frame(width: 32, height: 32)
                    .background(
                        isSelected ? Color.blue : Color.blue.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 9)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(badge)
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
