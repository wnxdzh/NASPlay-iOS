import AVFoundation
import SwiftUI

struct ReelDeckPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var viewModel: ReelDeckViewModel

    let session: ReelDeckPlayerSession

    @State private var activeVideoID: String?
    @State private var hudVisible = false
    @State private var longPressRate: Float = VideoScrubMath.savedLongPressRate
    @State private var baseRate: Float = 1.0
    @State private var isSpeedBoost = false
    @State private var deleteTarget: ReelDeckVideo?
    @State private var showDeleteAlert = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            pagingFeedView
            topHUDView

            GlobalRightEdgeHandleOverlay(dimmed: !hudVisible) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    NotificationCenter.default.post(name: .nasPlayOpenQuickSwitch, object: nil)
                }
            }
            .zIndex(60)
        }
        .preferredColorScheme(.dark)
        .rightEdgeSwipeBack(isEnabled: true, idleHint: "左滑回作者", releaseHint: "松手返回") {
            dismiss()
        }
        .onAppear {
            activeVideoID = session.initialVideoID
        }
        .alert("确认删除该视频？", isPresented: $showDeleteAlert) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("永久删除", role: .destructive) {
                if let target = deleteTarget {
                    deleteTarget = nil
                    Task { _ = await viewModel.deleteVideos(ids: [target.id]) }
                }
            }
        } message: {
            Text("删除后将从 NAS 硬盘永久移除，无法恢复。")
        }
    }

    private var pagingFeedView: some View {
        GeometryReader { geo in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(session.videos) { video in
                        pageView(for: video, size: geo.size)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $activeVideoID)
        }
        .ignoresSafeArea()
    }

    private var topHUDView: some View {
        VStack(spacing: 8) {
            if hudVisible {
                HStack(spacing: 10) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.author.name)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if let idx = session.videos.firstIndex(where: { $0.id == activeVideoID }) {
                            Text("\(idx + 1) / \(session.videos.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }

                    Spacer()

                    Menu {
                        ForEach(LongPressSpeedOption.allCases) { opt in
                            Button {
                                longPressRate = opt.rawValue
                                VideoScrubMath.saveLongPressRate(opt.rawValue)
                            } label: {
                                HStack {
                                    Text("长按 \(opt.label) 倍速")
                                    if longPressRate == opt.rawValue { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Label("\(Int(longPressRate))× 长按", systemImage: "forward.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 54)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if isSpeedBoost {
                HStack(spacing: 6) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("\(Int(longPressRate)).0× 倍速快进中")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, hudVisible ? 2 : 58)
                .transition(.scale.combined(with: .opacity))
            }

            Spacer()
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(hudVisible)
    }

    @ViewBuilder
    private func pageView(for video: ReelDeckVideo, size: CGSize) -> some View {
        ReelDeckVideoPage(
            video: video,
            isActive: activeVideoID == video.id,
            initialSeekSeconds: video.id == session.initialVideoID ? session.initialSeekSeconds : 0,
            baseURL: viewModel.baseURL,
            isFavorite: viewModel.favoriteIDs.contains(video.id),
            hudVisible: hudVisible,
            baseRate: baseRate,
            longPressRate: longPressRate,
            isSpeedBoost: $isSpeedBoost,
            onToggleHUD: {
                withAnimation(.easeInOut(duration: 0.2)) { hudVisible.toggle() }
            },
            onToggleFavorite: {
                Task { await viewModel.toggleFavorite(video.id) }
            },
            onRequestDelete: {
                deleteTarget = video
                showDeleteAlert = true
            },
            onChangeBaseRate: { r in
                baseRate = r
            },
            onReportProgress: { secs, dur in
                viewModel.recordProgress(videoId: video.id, time: secs, duration: dur)
            }
        )
        .frame(width: size.width, height: size.height)
        .id(video.id)
    }
}

private struct ReelDeckVideoPage: View {
    let video: ReelDeckVideo
    let isActive: Bool
    let initialSeekSeconds: Double
    let baseURL: String
    let isFavorite: Bool
    let hudVisible: Bool
    let baseRate: Float
    let longPressRate: Float
    @Binding var isSpeedBoost: Bool

    let onToggleHUD: () -> Void
    let onToggleFavorite: () -> Void
    let onRequestDelete: () -> Void
    let onChangeBaseRate: (Float) -> Void
    let onReportProgress: (Double, Double?) -> Void

    @State private var player: AVPlayer?
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isPaused = false
    @State private var isMuted = false
    @State private var isScrubbing = false
    @State private var scrubBaseSeconds: Double = 0
    @State private var scrubPreviewSeconds: Double = 0
    @State private var scrubHUDText: String?
    @State private var timeObserver: Any?
    @State private var didSeekInitial = false
    @State private var lastSavedReport: Double = 0
    @State private var lastScrubHapticStep: Int = -1

    private var displayedTime: Double {
        isScrubbing ? scrubPreviewSeconds : currentTime
    }

    private var progressRatio: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, displayedTime / duration))
    }

    var body: some View {
        ZStack {
            if let player {
                ReelDeckAVLayerView(player: player)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }

            VideoStageGestureOverlay(
                isActive: isActive,
                canScrub: duration > 0,
                isOverlayVisible: hudVisible || isPaused,
                onSingleTap: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                    onToggleHUD()
                },
                onDoubleTap: { _, _ in
                    onToggleFavorite()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                },
                onScrubBegin: {
                    isScrubbing = true
                    scrubBaseSeconds = currentTime
                    scrubPreviewSeconds = currentTime
                    lastScrubHapticStep = duration > 0 ? Int((currentTime / duration) * 20) : -1
                    player?.pause()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                },
                onScrubChanged: { dx, width in
                    guard isScrubbing, duration > 0 else { return }
                    let target = VideoScrubMath.targetSeconds(
                        baseSeconds: scrubBaseSeconds,
                        duration: duration,
                        dx: dx,
                        containerWidth: width
                    )
                    scrubPreviewSeconds = target
                    let step = Int((target / duration) * 20)
                    if step != lastScrubHapticStep {
                        lastScrubHapticStep = step
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
                    }
                    let deltaPct = Int((((target - scrubBaseSeconds) / duration) * 100).rounded())
                    let sign = deltaPct >= 0 ? "+" : ""
                    scrubHUDText = "\(ReelDeckFormatters.formatDuration(target)) / \(ReelDeckFormatters.formatDuration(duration)) (\(sign)\(deltaPct)%)"
                    player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .init(seconds: 0.12, preferredTimescale: 600), toleranceAfter: .init(seconds: 0.12, preferredTimescale: 600))
                },
                onScrubEnded: { _, _ in
                    let finalTarget = scrubPreviewSeconds
                    isScrubbing = false
                    scrubHUDText = nil
                    lastScrubHapticStep = -1
                    currentTime = finalTarget
                    player?.seek(to: CMTime(seconds: finalTarget, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    if !isPaused && isActive {
                        player?.rate = isSpeedBoost ? longPressRate : baseRate
                    }
                },
                onLongPressChanged: { active in
                    if active {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        isSpeedBoost = true
                        if !isPaused { player?.rate = longPressRate }
                    } else {
                        isSpeedBoost = false
                        if !isPaused { player?.rate = baseRate }
                    }
                }
            )
            .ignoresSafeArea()

            // Top scrub HUD positioned cleanly below Dynamic Island
            if let scrubHUDText {
                VStack {
                    Text(scrubHUDText)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 58)
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }

            // Center Play / Pause button when controls visible OR paused
            centerPlayPauseHUD

            // Right rail controls: simplified to 3 clean buttons (Favorite, Sound, More) positioned comfortably lower
            rightActionRail

            // Bottom tactile scrub bar
            if isActive && duration > 0 && (hudVisible || isScrubbing) {
                VStack {
                    Spacer()
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.24)).frame(height: isScrubbing ? 8 : 4)
                            Capsule().fill(Color.white).frame(width: w * progressRatio, height: isScrubbing ? 8 : 4)
                        }
                        .frame(height: 24)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    if !isScrubbing {
                                        isScrubbing = true
                                        lastScrubHapticStep = duration > 0 ? Int((currentTime / duration) * 20) : -1
                                        player?.pause()
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    }
                                    let ratio = max(0, min(1, val.location.x / w))
                                    let target = ratio * duration
                                    let step = Int(ratio * 20)
                                    if step != lastScrubHapticStep {
                                        lastScrubHapticStep = step
                                        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
                                    }
                                    scrubPreviewSeconds = target
                                    scrubHUDText = "\(ReelDeckFormatters.formatDuration(target)) / \(ReelDeckFormatters.formatDuration(duration))"
                                    player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .init(seconds: 0.12, preferredTimescale: 600), toleranceAfter: .init(seconds: 0.12, preferredTimescale: 600))
                                }
                                .onEnded { val in
                                    let ratio = max(0, min(1, val.location.x / w))
                                    let target = ratio * duration
                                    isScrubbing = false
                                    scrubHUDText = nil
                                    currentTime = target
                                    player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                                    if !isPaused && isActive { player?.rate = baseRate }
                                }
                        )
                    }
                    .frame(height: 24)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .zIndex(25)
            }
        }
        .onAppear { setupIfNeeded() }
        .onChange(of: isActive) { _, active in
            if active {
                setupIfNeeded()
                if !isPaused { player?.rate = baseRate }
            } else {
                player?.pause()
            }
        }
        .onDisappear { tearDown() }
    }

    @ViewBuilder
    private var centerPlayPauseHUD: some View {
        if (hudVisible || isPaused) && !isScrubbing {
            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    isPaused.toggle()
                    if isPaused {
                        player?.pause()
                    } else {
                        player?.rate = isSpeedBoost ? longPressRate : baseRate
                    }
                }
            } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .frame(width: 68, height: 68)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 14)
            }
            .buttonStyle(.plain)
            .transition(.scale(scale: 0.88).combined(with: .opacity))
            .zIndex(30)
        }
    }

    private var rightActionRail: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if hudVisible && !isScrubbing {
                    Text(video.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if let d = video.dateLabel { Text(d) }
                        if let sz = video.sizeBytes { Text(ReelDeckFormatters.formatBytes(sz)) }
                    }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.72))
                }
            }

            Spacer()

            VStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onToggleFavorite()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(isFavorite ? Color(red: 1.0, green: 0.22, blue: 0.37) : .white)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                        Text(isFavorite ? "已藏" : "收藏")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .frame(width: 58)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        isMuted.toggle()
                        player?.isMuted = isMuted
                    } label: {
                        Label(isMuted ? "取消静音" : "开启静音", systemImage: isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }

                    Menu("播放倍速") {
                        ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                            Button {
                                onChangeBaseRate(r)
                                if !isPaused && !isSpeedBoost { player?.rate = r }
                            } label: {
                                HStack {
                                    Text(String(format: "%.2g×", r))
                                    if baseRate == r { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        onRequestDelete()
                    } label: {
                        Label("从 NAS 删除", systemImage: "trash")
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                        Text("更多")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .frame(width: 58)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
            }
            .opacity(hudVisible ? 1.0 : 0.34)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, hudVisible ? 96 : 34)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .zIndex(40)
    }

    private func setupIfNeeded() {
        guard isActive else { return }
        if player == nil, let url = ReelDeckFormatters.resolveURL(baseURL: baseURL, path: video.streamUrl) {
            let item = AVPlayerItem(url: url)
            let p = AVPlayer(playerItem: item)
            p.actionAtItemEnd = .none
            p.isMuted = isMuted
            player = p

            let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
            timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
                let secs = time.seconds
                if secs.isFinite && secs >= 0 && !isScrubbing {
                    currentTime = secs
                    if abs(secs - lastSavedReport) >= 3.0 {
                        lastSavedReport = secs
                        onReportProgress(secs, duration > 0 ? duration : nil)
                    }
                }
                if let dur = p.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    duration = dur
                }
            }

            NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
                p.seek(to: .zero)
                if isActive && !isPaused { p.rate = baseRate }
            }

            if !didSeekInitial && initialSeekSeconds > 1.5 {
                didSeekInitial = true
                p.seek(to: CMTime(seconds: initialSeekSeconds, preferredTimescale: 600))
            }
            if !isPaused { p.rate = baseRate }
        }
    }

    private func tearDown() {
        if currentTime > 1.0 {
            onReportProgress(currentTime, duration > 0 ? duration : nil)
        }
        if let obs = timeObserver {
            player?.removeTimeObserver(obs)
            timeObserver = nil
        }
        player?.pause()
        player = nil
    }
}

private struct ReelDeckAVLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
