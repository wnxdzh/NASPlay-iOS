import SwiftUI
import UIKit

struct TriPickHeroVideoPlayerView: View {
    let session: HeroPresentationSession

    @EnvironmentObject private var viewModel: TriPickViewModel
    @EnvironmentObject private var playerPool: TriPickPlayerPool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var activeItemID: String?
    @State private var isOverlayVisible: Bool = false
    @State private var overlayHideTask: Task<Void, Never>?
    @State private var rightEdgeDragX: CGFloat = 0

    init(session: HeroPresentationSession) {
        self.session = session
        _activeItemID = State(initialValue: session.initialItem.id)
    }

    private var playlist: [TriPickItem] {
        switch session.playlistSource {
        case .explore:
            let live = viewModel.visibleExploreItems.filter(\.isVideoPlayable)
            return live.isEmpty ? (session.playlist.isEmpty ? [session.initialItem] : session.playlist) : live
        case .cached:
            let live = viewModel.cacheItems.map { $0.toPlayableItem() }
            return live.isEmpty ? (session.playlist.isEmpty ? [session.initialItem] : session.playlist) : live
        case .favorites:
            let live = viewModel.favorites.filter(\.isVideoPlayable)
            return live.isEmpty ? (session.playlist.isEmpty ? [session.initialItem] : session.playlist) : live
        case .fixed:
            return session.playlist.isEmpty ? [session.initialItem] : session.playlist
        }
    }

    private var activeItem: TriPickItem {
        playlist.first { $0.id == activeItemID } ?? session.initialItem
    }

    private var rightEdgeDismissProgress: Double {
        min(1.0, max(0.0, Double(-rightEdgeDragX) / 140.0))
    }

    var body: some View {
        GeometryReader { screenGeo in
            ZStack {
                Color.black.ignoresSafeArea()

                ZStack {
                    GeometryReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(playlist) { item in
                                    TriPickPlayerSlideView(
                                        item: item,
                                        isActive: activeItemID == item.id,
                                        isOverlayVisible: $isOverlayVisible,
                                        onDismiss: { closePlayer() },
                                        onScheduleAutoHide: { scheduleOverlayAutoHide() }
                                    )
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                                    .id(item.id)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollIndicators(.hidden)
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $activeItemID)
                    }
                    .ignoresSafeArea()

                // Top bar shown when overlay is toggled ON (hidden by default)
                if isOverlayVisible || playerPool.isUserPaused || playerPool.isSpeedBoostActive {
                    VStack(spacing: 8) {
                        if isOverlayVisible || playerPool.isUserPaused {
                            HStack(spacing: 10) {
                                Button {
                                    closePlayer()
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 38, height: 38)
                                        .background(.ultraThinMaterial, in: Circle())
                                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(activeItem.displayTitle)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        Text(activeItem.sourceEnum.displayName)
                                        if let idx = playlist.firstIndex(where: { $0.id == activeItem.id }) {
                                            Text("· \(idx + 1)/\(playlist.count)\(session.playlistSource == .explore && viewModel.hasMore ? "+" : "")")
                                                .monospacedDigit()
                                        }
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.65))
                                }

                                Spacer()

                                Menu {
                                    ForEach(LongPressSpeedOption.allCases) { opt in
                                        Button {
                                            playerPool.longPressSpeedRate = opt.rawValue
                                        } label: {
                                            HStack {
                                                Text("长按 \(opt.label) 倍速")
                                                if Int(playerPool.longPressSpeedRate) == Int(opt.rawValue) {
                                                    Image(systemName: "checkmark")
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    Text("长按\(Int(playerPool.longPressSpeedRate))×")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                }

                                if let urlStr = activeItem.preferredOriginURL, let url = URL(string: urlStr) {
                                    Button {
                                        openURL(url)
                                    } label: {
                                        Image(systemName: (activeItem.tweet?.isEmpty == false) ? "arrow.up.right.square" : "safari")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .frame(width: 38, height: 38)
                                            .background(.ultraThinMaterial, in: Circle())
                                            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                                    }
                                    .accessibilityLabel("打开出处链接")
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        if playerPool.isSpeedBoostActive {
                            HStack(spacing: 6) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("\(Int(playerPool.longPressSpeedRate)).0× 倍速快进中")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                        }

                        Spacer()
                    }
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Infinite pagination loading pill when swiping to the end of current page
                if session.playlistSource == .explore,
                   viewModel.isLoading,
                   let idx = playlist.firstIndex(where: { $0.id == activeItem.id }),
                   idx >= playlist.count - 2 {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(.white)
                            Text("正在加载下一批视频…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 16)
                    }
                    .allowsHitTesting(false)
                }
                // Global right-edge white pill (works inside TriPick fullscreen player)
                GlobalRightEdgeHandleOverlay(dimmed: !isOverlayVisible) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                        NotificationCenter.default.post(name: .nasPlayOpenQuickSwitch, object: nil)
                    }
                }
                .zIndex(60)
            }
            .scaleEffect(1.0 - CGFloat(rightEdgeDismissProgress) * 0.08)
            .offset(x: rightEdgeDragX * 0.42)
            .clipShape(RoundedRectangle(cornerRadius: CGFloat(rightEdgeDismissProgress) * 28, style: .continuous))

            if rightEdgeDragX < -10 {
                HStack {
                    Spacer()
                    Label(
                        TriPickGestureZone.shouldCommitRightEdgeExit(translationX: rightEdgeDragX, velocityX: 0) ? "松手返回" : "左滑退出",
                        systemImage: "chevron.left.circle.fill"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.6))
                    .padding(.trailing, 14)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    guard value.startLocation.x >= max(0, screenGeo.size.width - 44),
                          value.translation.width < 0,
                          abs(value.translation.width) > abs(value.translation.height) * 1.25 else {
                        return
                    }
                    rightEdgeDragX = min(0, value.translation.width)
                }
                .onEnded { value in
                    guard rightEdgeDragX < 0 else { return }
                    let predictedX = value.predictedEndTranslation.width
                    if TriPickGestureZone.shouldCommitRightEdgeExit(
                        translationX: value.translation.width,
                        velocityX: predictedX < -180 ? -400 : 0
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.75)
                        closePlayer()
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            rightEdgeDragX = 0
                        }
                    }
                }
        )
        .animation(.easeInOut(duration: 0.2), value: isOverlayVisible)
        }
        .onAppear {
            playerPool.setVisible(true)
            let initialID = activeItemID ?? session.initialItem.id
            activate(id: initialID)
            preloadMoreIfNeeded(currentID: initialID)
        }
        .onChange(of: activeItemID) { _, newID in
            guard let newID else { return }
            isOverlayVisible = false
            activate(id: newID)
            preloadMoreIfNeeded(currentID: newID)
        }
        .onChange(of: viewModel.items.count) { _, _ in
            // Newly loaded items appended at bottom -> pre-warm neighbor without restarting current video
            if session.playlistSource == .explore, let cur = activeItemID {
                preloadMoreIfNeeded(currentID: cur)
            }
        }
        .onDisappear {
            overlayHideTask?.cancel()
            playerPool.tearDownAll()
        }
    }

    private func activate(id: String) {
        guard let idx = playlist.firstIndex(where: { $0.id == id }) else { return }
        let item = playlist[idx]
        viewModel.recordHistory(item)
        var neighbors: [TriPickItem] = []
        if idx + 1 < playlist.count { neighbors.append(playlist[idx + 1]) }
        if idx - 1 >= 0 { neighbors.append(playlist[idx - 1]) }
        playerPool.activate(item: item, neighbors: neighbors, baseURL: viewModel.baseURL)
    }

    private func preloadMoreIfNeeded(currentID: String) {
        guard session.playlistSource == .explore,
              viewModel.hasMore,
              !viewModel.isLoading,
              let idx = playlist.firstIndex(where: { $0.id == currentID }),
              idx >= max(0, playlist.count - 5) else {
            return
        }
        Task {
            await viewModel.loadMoreExplore()
        }
    }

    private func closePlayer() {
        overlayHideTask?.cancel()
        playerPool.tearDownAll()
        dismiss()
    }

    private func scheduleOverlayAutoHide() {
        overlayHideTask?.cancel()
        guard isOverlayVisible, !playerPool.isUserPaused else { return }
        overlayHideTask = Task {
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled, !playerPool.isUserPaused else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                isOverlayVisible = false
            }
        }
    }
}

private struct TriPickPlayerSlideView: View {
    let item: TriPickItem
    let isActive: Bool
    @Binding var isOverlayVisible: Bool
    let onDismiss: () -> Void
    let onScheduleAutoHide: () -> Void

    @EnvironmentObject private var viewModel: TriPickViewModel
    @EnvironmentObject private var playerPool: TriPickPlayerPool
    @Environment(\.openURL) private var openURL

    @State private var isLayerReady = false
    @State private var isScrubbing = false
    @State private var scrubBaseSeconds: Double = 0
    @State private var scrubPreviewSeconds: Double = 0
    @State private var seekHUDTitle: String?
    @State private var seekHUDSubtitle: String?
    @State private var heartBursts: [UUID: CGPoint] = [:]

    private var shouldFill: Bool {
        viewModel.aspectMode == .fill
    }

    private var showControls: Bool {
        isActive && (isOverlayVisible || playerPool.isUserPaused)
    }

    private var displayDuration: Double {
        if isActive && playerPool.duration > 0 { return playerPool.duration }
        return item.duration ?? 0
    }

    private var displayTime: Double {
        if isScrubbing { return scrubPreviewSeconds }
        return isActive ? playerPool.currentTime : 0
    }

    private var progressRatio: Double {
        guard displayDuration > 0 else { return 0 }
        return min(1.0, max(0.0, displayTime / displayDuration))
    }

    private var showScrubBar: Bool {
        isActive && displayDuration > 0 && (showControls || isScrubbing || seekHUDTitle != nil)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if !shouldFill {
                    TriPickCoverImage(
                        url: item.coverURL(baseURL: viewModel.baseURL, highRes: true),
                        fallbackLabel: item.sourceEnum.displayName,
                        contentMode: .fill
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 38)
                    .overlay(Color.black.opacity(0.55))
                    .clipped()
                }

                NativePlayerLayerView(
                    player: playerPool.player(for: item.id),
                    shouldFill: shouldFill,
                    isReadyForDisplay: $isLayerReady
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()

                // Hero cover bridges card zoom seamlessly into first rendered video frame
                if !isLayerReady {
                    TriPickCoverImage(
                        url: item.coverURL(baseURL: viewModel.baseURL, highRes: true),
                        fallbackLabel: item.sourceEnum.displayName,
                        contentMode: shouldFill ? .fill : .fit
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .transition(.opacity)
                }

                TriPickStageGestureOverlay(
                    isActive: isActive,
                    canScrub: displayDuration > 0,
                    isOverlayVisible: showControls,
                    onSingleTap: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isOverlayVisible.toggle()
                        }
                        if isOverlayVisible { onScheduleAutoHide() }
                    },
                    onDoubleTap: { loc, size in
                        handleDoubleTap(at: loc, in: size)
                    },
                    onScrubBegin: {
                        guard isActive, displayDuration > 0 else { return }
                        isScrubbing = true
                        scrubBaseSeconds = playerPool.currentTime
                        scrubPreviewSeconds = scrubBaseSeconds
                        playerPool.beginScrubbing()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    },
                    onScrubChanged: { dx, width in
                        guard isScrubbing, displayDuration > 0 else { return }
                        let target = VideoScrubMath.targetSeconds(
                            baseSeconds: scrubBaseSeconds,
                            duration: displayDuration,
                            dx: dx,
                            containerWidth: width
                        )
                        scrubPreviewSeconds = target
                        playerPool.previewScrub(to: target)

                        let pct = Int(((target / displayDuration) * 100).rounded())
                        let deltaPct = Int((((target - scrubBaseSeconds) / displayDuration) * 100).rounded())
                        let sign = deltaPct > 0 ? "+" : ""
                        seekHUDTitle = "\(pct)% \(sign)\(deltaPct)%"
                        seekHUDSubtitle = "\(TriPickFormatters.formatDuration(target)) / \(TriPickFormatters.formatDuration(displayDuration))"
                    },
                    onScrubEnded: { _, _ in
                        guard isScrubbing else { return }
                        let finalTarget = scrubPreviewSeconds
                        isScrubbing = false
                        playerPool.endScrubbing(commitTarget: finalTarget)
                        clearSeekHUDAfterDelay()
                        onScheduleAutoHide()
                    },
                    onLongPressChanged: { boosting in
                        if boosting { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            playerPool.setSpeedBoost(boosting)
                        }
                    }
                )
                .frame(width: geo.size.width, height: geo.size.height)

                if showControls || isScrubbing {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 120)
                        Spacer()
                        LinearGradient(colors: [.clear, .black.opacity(0.76)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 260)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                ForEach(Array(heartBursts.keys), id: \.self) { key in
                    if let pt = heartBursts[key] {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 80, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.48))
                            .position(pt)
                            .allowsHitTesting(false)
                    }
                }

                // Center HUD only for buffering/error/play-pause (NO center Seek HUD)
                if isActive {
                    centerHUD
                }

                // Top Dynamic Island / Top-edge Seek Pill
                if isActive, let seekHUDTitle {
                    VStack {
                        DynamicIslandSeekPill(
                            title: seekHUDTitle,
                            subtitle: seekHUDSubtitle ?? "",
                            progressRatio: progressRatio,
                            fallbackTopSafeArea: geo.safeAreaInsets.top
                        )
                        Spacer()
                    }
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
                    .zIndex(50)
                }

                // Right Action Bar (ALWAYS visible; faint translucent when idle, full opacity when overlay revealed)
                if isActive {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            rightActions
                                .opacity(showControls ? 1.0 : 0.34)
                                .animation(.easeInOut(duration: 0.22), value: showControls)
                        }
                        .padding(.trailing, 10)
                        .padding(.bottom, showControls ? 104 : 34)
                    }
                    .zIndex(30)
                }

                VStack(spacing: 0) {
                    Spacer()

                    if showControls && !isScrubbing {
                        HStack(alignment: .bottom, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.displayTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                HStack(spacing: 8) {
                                    Text("\(TriPickFormatters.formatDuration(displayTime)) / \(TriPickFormatters.formatDuration(displayDuration))")
                                        .monospacedDigit()
                                    if playerPool.basePlaybackRate != 1.0 {
                                        Text(String(format: "· %.2g×", playerPool.basePlaybackRate))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.72))
                            }
                            Spacer(minLength: 72)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                        .transition(.opacity)

                        if displayDuration > 0 {
                            quickSeekRow
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                                .transition(.opacity)
                        }
                    }

                    if showScrubBar {
                        scrubBarView(width: geo.size.width - 32)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 26)
                            .transition(.opacity)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .animation(.easeInOut(duration: 0.2), value: showControls)
            .animation(.easeInOut(duration: 0.15), value: showScrubBar)
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: seekHUDTitle != nil)
        }
    }

    @ViewBuilder
    private var centerHUD: some View {
        if playerPool.hasError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text("视频加载失败（源已失效或代理超时）")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                Button("返回") { onDismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else if playerPool.isBuffering && isLayerReady && seekHUDTitle == nil {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .padding(18)
                .background(.ultraThinMaterial, in: Circle())
                .allowsHitTesting(false)
        } else if showControls && !isScrubbing {
            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    playerPool.togglePlayPause()
                }
                onScheduleAutoHide()
            } label: {
                Image(systemName: playerPool.isUserPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
        }
    }

    private var rightActions: some View {
        let fav = viewModel.isFavorited(item)
        let cacheState = viewModel.cacheState(for: item)
        return VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.toggleFavorite(item)
                if showControls { onScheduleAutoHide() }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: fav ? "heart.fill" : "heart")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(fav ? Color(red: 1.0, green: 0.36, blue: 0.48) : .white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                    Text(fav ? "已藏" : "收藏")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .frame(width: 58)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.source == "pektino" || item.source == "twiclip" {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await viewModel.triggerCacheToNAS(item) }
                    if showControls { onScheduleAutoHide() }
                } label: {
                    VStack(spacing: 4) {
                        Group {
                            switch cacheState {
                            case .cached:
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.54))
                            case .downloading:
                                ProgressView().tint(.white)
                            case .idle:
                                Image(systemName: "arrow.down.to.line")
                                    .foregroundStyle(.white)
                            }
                        }
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())

                        Text(cacheState == .cached ? "已缓存" : "存NAS")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .frame(width: 58)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    playerPool.isMuted.toggle()
                    if showControls { onScheduleAutoHide() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: playerPool.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(playerPool.isMuted ? .orange : .white)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                        Text(playerPool.isMuted ? "静音" : "声音")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .frame(width: 58)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Menu {
                if item.source == "pektino" || item.source == "twiclip" {
                    Button {
                        playerPool.isMuted.toggle()
                        if showControls { onScheduleAutoHide() }
                    } label: {
                        Label(playerPool.isMuted ? "取消静音" : "开启静音", systemImage: playerPool.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                }

                if let originStr = item.preferredOriginURL, let originURL = URL(string: originStr) {
                    Button {
                        openURL(originURL)
                        if showControls { onScheduleAutoHide() }
                    } label: {
                        Label((item.tweet?.isEmpty == false) ? "打开原推特" : "打开来源网页", systemImage: "safari")
                    }

                    Button {
                        UIPasteboard.general.string = originStr
                        viewModel.showToast("已复制出处链接")
                        if showControls { onScheduleAutoHide() }
                    } label: {
                        Label("复制出处链接", systemImage: "doc.on.doc")
                    }

                    Divider()
                }

                Button {
                    viewModel.aspectMode = (viewModel.aspectMode == .fit) ? .fill : .fit
                    if showControls { onScheduleAutoHide() }
                } label: {
                    Label(viewModel.aspectMode == .fit ? "切换为沉浸铺满" : "切换为完整画面", systemImage: "aspectratio")
                }

                Menu("播放倍速") {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                        Button {
                            playerPool.basePlaybackRate = r
                            if showControls { onScheduleAutoHide() }
                        } label: {
                            HStack {
                                Text(String(format: "%.2g×", r))
                                if playerPool.basePlaybackRate == r { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                    Text("更多")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .frame(width: 58)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
        }
    }

    private var quickSeekRow: some View {
        let steps: [(label: String, ratio: Double)] = [
            ("-10%", -0.10), ("-5%", -0.05), ("+5%", 0.05), ("+10%", 0.10), ("+25%", 0.25)
        ]
        return HStack(spacing: 8) {
            ForEach(steps, id: \.label) { step in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    playerPool.seekByRatio(step.ratio)
                    onScheduleAutoHide()
                    flashHUD(deltaRatio: step.ratio)
                } label: {
                    Text(step.label)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func scrubBarView(width: CGFloat) -> some View {
        let barWidth = max(1, width)
        let h: CGFloat = isScrubbing ? 9 : 4
        let pct = Int((progressRatio * 100).rounded())
        let cachePct = Int((playerPool.tempCacheProgress * 100).rounded())

        return VStack(spacing: 4) {
            HStack {
                Text(TriPickFormatters.formatDuration(displayTime))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                if playerPool.tempCacheProgress > 0.01 && playerPool.tempCacheProgress < 0.999 {
                    Text("已加载 \(cachePct)% · \(pct)% · \(TriPickFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                } else if playerPool.tempCacheProgress >= 0.999 {
                    Text("已就绪 · \(pct)% · \(TriPickFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.48, green: 0.92, blue: 0.68).opacity(0.88))
                } else {
                    Text("\(pct)% · \(TriPickFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.24)).frame(width: barWidth, height: h)
                Capsule().fill(.white.opacity(0.42)).frame(width: barWidth * CGFloat(playerPool.bufferedRatio), height: h)
                Capsule().fill(.white).frame(width: barWidth * CGFloat(progressRatio), height: h)
                Circle()
                    .fill(.white)
                    .frame(width: isScrubbing ? 16 : 11, height: isScrubbing ? 16 : 11)
                    .offset(x: max(0, min(barWidth - (isScrubbing ? 16 : 11), barWidth * CGFloat(progressRatio) - (isScrubbing ? 8 : 5.5))))
            }
            .frame(height: 26)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard displayDuration > 0 else { return }
                        if !isScrubbing {
                            isScrubbing = true
                            playerPool.beginScrubbing()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        let ratio = min(1.0, max(0.0, Double(val.location.x / barWidth)))
                        let target = ratio * displayDuration
                        scrubPreviewSeconds = target
                        playerPool.previewScrub(to: target)
                        seekHUDTitle = "\(Int((ratio * 100).rounded()))%"
                        seekHUDSubtitle = "\(TriPickFormatters.formatDuration(target)) / \(TriPickFormatters.formatDuration(displayDuration))"
                    }
                    .onEnded { val in
                        guard displayDuration > 0 else { isScrubbing = false; playerPool.endScrubbing(); return }
                        let ratio = min(1.0, max(0.0, Double(val.location.x / barWidth)))
                        let target = ratio * displayDuration
                        isScrubbing = false
                        playerPool.endScrubbing(commitTarget: target)
                        clearSeekHUDAfterDelay()
                        onScheduleAutoHide()
                    }
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isScrubbing)
        }
    }

    private func handleDoubleTap(at loc: CGPoint, in size: CGSize) {
        guard isActive else { return }
        if loc.x < size.width * 0.28 && displayDuration > 0 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            playerPool.seekByRatio(-0.10)
            flashHUD(deltaRatio: -0.10)
        } else if loc.x > size.width * 0.72 && displayDuration > 0 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            playerPool.seekByRatio(0.10)
            flashHUD(deltaRatio: 0.10)
        } else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if !viewModel.isFavorited(item) { viewModel.toggleFavorite(item) }
            let id = UUID()
            heartBursts[id] = loc
            Task {
                try? await Task.sleep(for: .milliseconds(750))
                heartBursts.removeValue(forKey: id)
            }
        }
    }

    private func flashHUD(deltaRatio: Double) {
        let pct = displayDuration > 0 ? Int(((playerPool.currentTime / displayDuration) * 100).rounded()) : 0
        let deltaPct = Int((deltaRatio * 100).rounded())
        let sign = deltaPct > 0 ? "+" : ""
        seekHUDTitle = "\(pct)% \(sign)\(deltaPct)%"
        seekHUDSubtitle = "\(TriPickFormatters.formatDuration(playerPool.currentTime)) / \(TriPickFormatters.formatDuration(displayDuration))"
        clearSeekHUDAfterDelay()
    }

    private func clearSeekHUDAfterDelay() {
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !isScrubbing {
                withAnimation(.easeOut(duration: 0.2)) {
                    seekHUDTitle = nil
                    seekHUDSubtitle = nil
                }
            }
        }
    }
}
