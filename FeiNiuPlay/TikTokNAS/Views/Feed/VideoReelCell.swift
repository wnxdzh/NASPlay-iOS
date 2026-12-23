import SwiftUI

struct HeartBurst: Identifiable {
    let id = UUID()
    let point: CGPoint
}

struct VideoReelCell: View {
    let video: VideoItem
    let isActive: Bool
    let onShowDetails: () -> Void

    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var playerPool: VideoPlayerPool

    @State private var isLayerReady = false
    @State private var heartBursts: [HeartBurst] = []
    @State private var seekHUDTitle: String?
    @State private var seekHUDSubtitle: String?
    @State private var isScrubbing = false
    @State private var scrubBaseSeconds: Double = 0
    @State private var scrubPreviewSeconds: Double = 0
    @State private var showDeleteAlert = false

    private var shouldFillScreen: Bool {
        viewModel.aspectMode.shouldFill(for: video)
    }

    private var isFavorited: Bool {
        viewModel.isFavorited(video.id)
    }

    private var isOverlayVisible: Bool {
        isActive && (viewModel.isFeedOverlayVisible || playerPool.isUserPaused)
    }

    private var isProgressBarVisible: Bool {
        isActive && displayDuration > 0 && (isOverlayVisible || isScrubbing || seekHUDTitle != nil)
    }

    private var displayDuration: Double {
        if isActive && playerPool.duration > 0 {
            return playerPool.duration
        }
        return Double(video.duration ?? 0)
    }

    private var displayTime: Double {
        if isScrubbing {
            return scrubPreviewSeconds
        }
        return isActive ? playerPool.currentTime : 0
    }

    private var progressRatio: Double {
        guard displayDuration > 0 else { return 0 }
        return min(1.0, max(0.0, displayTime / displayDuration))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                // Ambient blurred cover backdrop for landscape / fit videos
                if !shouldFillScreen {
                    NASCoverImage(url: video.coverURL(baseURL: viewModel.baseURL), contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 38)
                        .overlay(Color.black.opacity(0.55))
                        .clipped()
                }

                // Native GPU AVPlayerLayer
                NativePlayerLayerView(
                    player: playerPool.player(for: video.id),
                    shouldFill: shouldFillScreen,
                    isReadyForDisplay: $isLayerReady
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()

                // Cover cross-fade placeholder until first video frame renders
                if !isLayerReady {
                    NASCoverImage(
                        url: video.coverURL(baseURL: viewModel.baseURL),
                        contentMode: shouldFillScreen ? .fill : .fit
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .transition(.opacity)
                }

                // Unified Gesture Canvas (tap in center only, double-tap, horizontal scrub, long press)
                VideoStageGestureOverlay(
                    isActive: isActive,
                    canScrub: displayDuration > 0,
                    isOverlayVisible: isOverlayVisible,
                    onSingleTap: { handleSingleTap() },
                    onDoubleTap: { loc, sz in handleDoubleTap(at: loc, in: sz) },
                    onScrubBegin: { beginFullScreenHorizontalScrub() },
                    onScrubChanged: { dx, width in updateFullScreenHorizontalScrub(dx: dx, width: width) },
                    onScrubEnded: { _, _ in endFullScreenHorizontalScrub() },
                    onLongPressChanged: { boosting in
                        if boosting {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            playerPool.setSpeedBoost(boosting)
                        }
                    }
                )
                .frame(width: geo.size.width, height: geo.size.height)

                // Legibility gradients ONLY when controls or scrubbing are visible
                if isOverlayVisible || isScrubbing {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.45), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 120)

                        Spacer()

                        LinearGradient(
                            colors: [.clear, .black.opacity(0.75)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 260)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Floating double-tap hearts
                ForEach(heartBursts) { burst in
                    FloatingHeartView()
                        .position(burst.point)
                        .allowsHitTesting(false)
                }

                // Center Play/Pause or Buffering (no center Seek HUD so video stays unobstructed!)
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

                // Right Action Bar (ALWAYS visible on active video; translucent when idle, opaque when overlay revealed)
                if isActive {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            rightActionBar
                                .opacity(isOverlayVisible ? 1.0 : 0.34)
                                .animation(.easeInOut(duration: 0.22), value: isOverlayVisible)
                        }
                        .padding(.trailing, 10)
                        .padding(.bottom, isOverlayVisible ? 176 : 120)
                    }
                    .zIndex(30)
                }

                // Metadata + Quick Seek Pills + Tactile Scrub Bar
                VStack(spacing: 0) {
                    Spacer()

                    if isOverlayVisible && !isScrubbing {
                        HStack(alignment: .bottom, spacing: 12) {
                            metadataOverlay
                            Spacer(minLength: 72)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                        .transition(.opacity)

                        if displayDuration > 0 {
                            quickSeekPills
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                                .transition(.opacity)
                        }
                    }

                    if isProgressBarVisible {
                        tactileScrubBar(width: geo.size.width - 32)
                            .padding(.horizontal, 16)
                            .padding(.bottom, isOverlayVisible ? 78 : 28)
                            .transition(.opacity)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .animation(.easeInOut(duration: 0.2), value: isOverlayVisible)
            .animation(.easeInOut(duration: 0.15), value: isProgressBarVisible)
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: seekHUDTitle != nil)
        }
        .alert("从飞牛 NAS 永久删除？", isPresented: $showDeleteAlert) {
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                Task { _ = await viewModel.deleteVideoFromNAS(video) }
            }
        } message: {
            Text("将直接删除 NAS 磁盘上的「\(video.title)」，此操作不可撤销。")
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private var centerHUD: some View {
        if playerPool.isBuffering && isLayerReady && seekHUDTitle == nil {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .padding(18)
                .background(.ultraThinMaterial, in: Circle())
                .allowsHitTesting(false)
        } else if isOverlayVisible && !isScrubbing {
            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    playerPool.togglePlayPause()
                }
                if !playerPool.isUserPaused {
                    viewModel.scheduleOverlayAutoHide()
                }
            } label: {
                Image(systemName: playerPool.isUserPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(width: 68, height: 68)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 14)
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
    }

    private var metadataOverlay: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Label(video.folderName, systemImage: "folder.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())

                if let resolution = video.resolution, !resolution.isEmpty {
                    Text(resolution)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.12), in: Capsule())
                }
            }

            Text(video.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.55), radius: 4, y: 1)

            HStack(spacing: 8) {
                Text("\(NASFormatters.formatDuration(displayTime)) / \(NASFormatters.formatDuration(displayDuration))")
                    .monospacedDigit()
                if let size = video.size, size > 0 {
                    Text("· \(NASFormatters.formatBytes(size))")
                }
                if playerPool.basePlaybackRate != 1.0 {
                    Text(String(format: "· %.2g×", playerPool.basePlaybackRate))
                        .foregroundStyle(Color.accentColor)
                        .fontWeight(.semibold)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.68))
        }
    }

    private var quickSeekPills: some View {
        let steps: [(label: String, ratio: Double)] = [
            ("-10%", -0.10),
            ("-5%", -0.05),
            ("+5%", 0.05),
            ("+10%", 0.10),
            ("+25%", 0.25),
        ]
        return HStack(spacing: 8) {
            ForEach(steps, id: \.label) { step in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    playerPool.seekByRatio(step.ratio)
                    viewModel.scheduleOverlayAutoHide()
                    flashProportionalHUD(deltaRatio: step.ratio)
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

    private var rightActionBar: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if isOverlayVisible { viewModel.scheduleOverlayAutoHide() }
                Task { await viewModel.toggleFavorite(for: video) }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: isFavorited ? "heart.fill" : "heart")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(isFavorited ? Color(red: 1.0, green: 0.22, blue: 0.37) : .white)
                        .symbolEffect(.bounce, value: isFavorited)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    Text(isFavorited ? "已藏" : "收藏")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .frame(width: 58)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if isOverlayVisible { viewModel.scheduleOverlayAutoHide() }
                playerPool.isMuted.toggle()
                viewModel.showToast(playerPool.isMuted ? "已开启静音" : "声音已恢复")
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: playerPool.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(playerPool.isMuted ? .orange : .white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    Text(playerPool.isMuted ? "静音" : "声音")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .frame(width: 58)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if isOverlayVisible { viewModel.scheduleOverlayAutoHide() }
                viewModel.cycleAspectMode()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: viewModel.aspectMode.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    Text(shouldFillScreen ? "铺满" : "完整")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                }
                .frame(width: 58)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Menu("播放倍速") {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        Button {
                            playerPool.basePlaybackRate = rate
                            if isOverlayVisible { viewModel.scheduleOverlayAutoHide() }
                        } label: {
                            HStack {
                                Text(String(format: "%.2g×", rate))
                                if playerPool.basePlaybackRate == rate {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Button {
                    onShowDetails()
                } label: {
                    Label("媒体信息", systemImage: "info.circle")
                }

                Divider()

                Button(role: .destructive) {
                    showDeleteAlert = true
                } label: {
                    Label("从 NAS 删除", systemImage: "trash")
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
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

    private func tactileScrubBar(width: CGFloat) -> some View {
        let barWidth = max(1, width)
        let activeHeight: CGFloat = isScrubbing ? 9 : 4
        let pct = Int((progressRatio * 100).rounded())
        let cachePct = Int((playerPool.tempCacheProgress * 100).rounded())

        return VStack(spacing: 4) {
            HStack {
                Text(NASFormatters.formatDuration(displayTime))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                if playerPool.tempCacheProgress > 0.01 && playerPool.tempCacheProgress < 0.999 {
                    Text("已加载 \(cachePct)% · \(pct)% · \(NASFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                } else if playerPool.tempCacheProgress >= 0.999 {
                    Text("已就绪 · \(pct)% · \(NASFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.48, green: 0.92, blue: 0.68).opacity(0.88))
                } else {
                    Text("\(pct)% · \(NASFormatters.formatDuration(displayDuration))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.24))
                    .frame(width: barWidth, height: activeHeight)

                Capsule()
                    .fill(.white.opacity(0.42))
                    .frame(width: barWidth * CGFloat(playerPool.bufferedRatio), height: activeHeight)

                Capsule()
                    .fill(.white)
                    .frame(width: barWidth * CGFloat(progressRatio), height: activeHeight)

                Circle()
                    .fill(.white)
                    .frame(width: isScrubbing ? 16 : 11, height: isScrubbing ? 16 : 11)
                    .shadow(color: .black.opacity(0.45), radius: 4)
                    .offset(x: max(0, min(barWidth - (isScrubbing ? 16 : 11), barWidth * CGFloat(progressRatio) - (isScrubbing ? 8 : 5.5))))
            }
            .frame(height: 26)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard displayDuration > 0 else { return }
                        if !isScrubbing {
                            isScrubbing = true
                            playerPool.beginScrubbing()
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        let ratio = min(1.0, max(0.0, Double(value.location.x / barWidth)))
                        let target = ratio * displayDuration
                        scrubPreviewSeconds = target
                        playerPool.previewScrub(to: target)
                        seekHUDTitle = "\(Int((ratio * 100).rounded()))%"
                        seekHUDSubtitle = "\(NASFormatters.formatDuration(target)) / \(NASFormatters.formatDuration(displayDuration))"
                    }
                    .onEnded { value in
                        guard displayDuration > 0 else {
                            isScrubbing = false
                            playerPool.endScrubbing()
                            return
                        }
                        let ratio = min(1.0, max(0.0, Double(value.location.x / barWidth)))
                        let target = ratio * displayDuration
                        isScrubbing = false
                        playerPool.endScrubbing(commitTarget: target)
                        clearSeekHUDAfterDelay()
                        if isOverlayVisible { viewModel.scheduleOverlayAutoHide() }
                    }
            )
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isScrubbing)
        }
    }

    // MARK: - Full-screen Horizontal Scrub Handlers

    private func beginFullScreenHorizontalScrub() {
        guard isActive, displayDuration > 0 else { return }
        isScrubbing = true
        scrubBaseSeconds = playerPool.currentTime
        scrubPreviewSeconds = scrubBaseSeconds
        playerPool.beginScrubbing()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func updateFullScreenHorizontalScrub(dx: CGFloat, width: CGFloat) {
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
        seekHUDSubtitle = "\(NASFormatters.formatDuration(target)) / \(NASFormatters.formatDuration(displayDuration))"
    }

    private func endFullScreenHorizontalScrub() {
        guard isScrubbing else { return }
        let finalTarget = scrubPreviewSeconds
        isScrubbing = false
        playerPool.endScrubbing(commitTarget: finalTarget)
        clearSeekHUDAfterDelay()
        if isOverlayVisible {
            viewModel.scheduleOverlayAutoHide()
        }
    }

    // MARK: - Tap Handlers

    private func handleSingleTap() {
        guard isActive else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        viewModel.toggleFeedOverlay()
    }

    private func handleDoubleTap(at location: CGPoint, in size: CGSize) {
        guard isActive else { return }
        if location.x < size.width * 0.28 && displayDuration > 0 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            playerPool.seekByRatio(-0.10)
            flashProportionalHUD(deltaRatio: -0.10)
        } else if location.x > size.width * 0.72 && displayDuration > 0 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            playerPool.seekByRatio(0.10)
            flashProportionalHUD(deltaRatio: 0.10)
        } else {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let burst = HeartBurst(point: location)
            heartBursts.append(burst)
            Task {
                await viewModel.toggleFavorite(for: video, forceFavoriteOnly: true)
                try? await Task.sleep(for: .milliseconds(900))
                heartBursts.removeAll { $0.id == burst.id }
            }
        }
    }

    private func flashProportionalHUD(deltaRatio: Double) {
        let pct = displayDuration > 0 ? Int(((playerPool.currentTime / displayDuration) * 100).rounded()) : 0
        let deltaPct = Int((deltaRatio * 100).rounded())
        let sign = deltaPct > 0 ? "+" : ""
        seekHUDTitle = "\(pct)% \(sign)\(deltaPct)%"
        seekHUDSubtitle = "\(NASFormatters.formatDuration(playerPool.currentTime)) / \(NASFormatters.formatDuration(displayDuration))"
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

private struct FloatingHeartView: View {
    @State private var appeared = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 82, weight: .bold))
            .foregroundStyle(
                LinearGradient(
                    colors: [Color(red: 1.0, green: 0.35, blue: 0.48), Color(red: 1.0, green: 0.14, blue: 0.33)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .shadow(color: Color(red: 1.0, green: 0.18, blue: 0.35).opacity(0.55), radius: 18)
            .scaleEffect(appeared ? 1.25 : 0.4)
            .opacity(appeared ? 0.0 : 1.0)
            .offset(y: appeared ? -68 : 0)
            .rotationEffect(.degrees(appeared ? -8 : 6))
            .onAppear {
                withAnimation(.easeOut(duration: 0.78)) {
                    appeared = true
                }
            }
    }
}
