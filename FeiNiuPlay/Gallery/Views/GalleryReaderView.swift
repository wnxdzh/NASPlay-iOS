import SwiftUI
import UIKit

struct GalleryReaderLaunchContext: Identifiable {
    let id = UUID()
    let source: GalleryPluginSource
    let author: GalleryAuthor
    let volumes: [GalleryVolume]
    let initialVolume: GalleryVolume
    let initialIndex: Int
}

struct GalleryReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: GalleryLibraryStore
    let context: GalleryReaderLaunchContext

    @State private var payload: GalleryReaderPayload?
    @State private var currentIndex: Int = 0
    @State private var mode: GalleryReadingMode
    @State private var hudVisible = true
    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var showDeleteAlert = false
    @State private var isManaging = false
    @State private var isPressingForManage = false
    @State private var selectedIds: Set<String> = []
    @State private var seamlessStrip: Bool = UserDefaults.standard.object(forKey: "feiniu_gallery_seamless") as? Bool ?? true
    @State private var showDateDividers: Bool = UserDefaults.standard.object(forKey: "feiniu_gallery_dates") as? Bool ?? false
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var toastText: String?

    init(store: GalleryLibraryStore, context: GalleryReaderLaunchContext) {
        self.store = store
        self.context = context
        let saved = UserDefaults.standard.string(forKey: "feiniu_gallery_mode_\(context.source.id)")
        let initialMode = saved.flatMap(GalleryReadingMode.init(rawValue:)) ?? context.source.preferredMode
        _mode = State(initialValue: initialMode)
        _currentIndex = State(initialValue: max(0, context.initialIndex))
    }

    private var authHeaders: [String: String] {
        store.client.authHeaders(for: context.source)
    }

    private var currentImage: GalleryImage? {
        guard let imgs = payload?.images, currentIndex >= 0, currentIndex < imgs.count else { return nil }
        return imgs[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLoading {
                ProgressView("加载分卷中...")
                    .tint(.white)
                    .foregroundStyle(.white.opacity(0.8))
            } else if let errorMsg {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(errorMsg)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    HStack(spacing: 12) {
                        Button("返回") { dismiss() }
                            .buttonStyle(.bordered)
                        Button("重试") {
                            Task { await loadVolume(context.initialVolume, targetIndex: currentIndex) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if let payload {
                if isManaging {
                    manageGridView(payload)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.92).combined(with: .opacity),
                            removal: .scale(scale: 0.95).combined(with: .opacity)
                        ))
                } else {
                    readerStage(payload)
                        .scaleEffect(isPressingForManage ? 0.972 : 1.0)
                        .animation(.easeOut(duration: 0.16), value: isPressingForManage)

                    if isPressingForManage && context.source.kind == .localGallery {
                        VStack {
                            Label("松手前震动提示后进入管理…", systemImage: "hand.tap.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.28), lineWidth: 0.8))
                                .padding(.top, 54)
                            Spacer()
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }

                    if hudVisible && !isPressingForManage {
                        VStack(spacing: 0) {
                            topHud(payload)
                            Spacer()
                            bottomActionDock(payload)
                            bottomHud(payload)
                        }
                        .transition(.opacity)
                    }
                }
            }

            if let toastText {
                VStack {
                    Spacer()
                    Text(toastText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
                        .padding(.bottom, 130)
                }
                .allowsHitTesting(false)
            }
        }
        .statusBarHidden(!hudVisible)
        .rightEdgeSwipeBack(isEnabled: !isManaging, idleHint: "左滑退出阅读", releaseHint: "松手返回") {
            dismiss()
        }
        .task {
            await loadVolume(context.initialVolume, targetIndex: context.initialIndex)
        }
        .onDisappear {
            store.flushPendingProgress()
            GalleryImagePipeline.shared.clearPageRAMCache()
        }
        .alert("确认删除所选的 \(selectedIds.count) 张图片？", isPresented: $showDeleteAlert) {
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                Task { await performBatchDelete() }
            }
        } message: {
            Text("删除后将从 NAS 硬盘永久移除，无法恢复。")
        }
    }

    @ViewBuilder
    private func readerStage(_ payload: GalleryReaderPayload) -> some View {
        if mode == .strip {
            stripStage(payload)
        } else {
            pagedStage(payload, isRTL: mode == .pagedRTL)
        }
    }

    private func stripStage(_ payload: GalleryReaderPayload) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: seamlessStrip ? 0 : 4) {
                    ForEach(Array(payload.images.enumerated()), id: \.element.id) { idx, img in
                        if showDateDividers && (idx == 0 || (img.dateLabel != nil && img.dateLabel != payload.images[idx - 1].dateLabel)) {
                            if let d = img.dateLabel {
                                HStack {
                                    Text(d)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.cyan)
                                    Rectangle()
                                        .fill(.white.opacity(0.12))
                                        .frame(height: 1)
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            }
                        }
                        GalleryMemoryPageView(url: img.imageURL, authHeaders: authHeaders, contentMode: .fit)
                            .id(idx)
                            .onAppear {
                                updateIndex(idx, payload: payload)
                            }
                    }

                    if let nextVol = payload.nextVolume {
                        Button {
                            Task { await loadVolume(nextVol, targetIndex: 0, toast: "已进入下一卷 · \(nextVol.name)") }
                        } label: {
                            VStack(spacing: 6) {
                                Text("本卷已浏览完毕")
                                    .font(.headline)
                                Text("点击无缝进入下一卷：\(nextVol.name)（\(nextVol.imageCount) 张）")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.72))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.2), lineWidth: 1))
                            .padding(20)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("已是最后一卷")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(.vertical, 36)
                    }
                }
                .padding(.top, seamlessStrip ? 0 : 56)
                .padding(.bottom, 120)
            }
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { hudVisible.toggle() }
            }
            .onLongPressGesture(minimumDuration: 0.42, maximumDistance: 24) {
                enterManageMode()
            } onPressingChanged: { pressing in
                if context.source.kind == .localGallery {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isPressingForManage = pressing
                    }
                }
            }
            .onAppear {
                if currentIndex > 0 && currentIndex < payload.images.count {
                    DispatchQueue.main.async {
                        proxy.scrollTo(currentIndex, anchor: .top)
                    }
                }
            }
        }
    }

    private func pagedStage(_ payload: GalleryReaderPayload, isRTL: Bool) -> some View {
        GeometryReader { geo in
            ZStack {
                if let img = currentImage {
                    GalleryMemoryPageView(url: img.imageURL, authHeaders: authHeaders, contentMode: .fit)
                        .scaleEffect(zoomScale)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { val in
                        zoomScale = max(1.0, min(lastZoomScale * val, 4.0))
                    }
                    .onEnded { _ in
                        lastZoomScale = zoomScale
                        if zoomScale < 1.05 {
                            withAnimation(.easeOut(duration: 0.18)) {
                                zoomScale = 1.0
                                lastZoomScale = 1.0
                            }
                        }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 36)
                    .onEnded { val in
                        guard zoomScale <= 1.05,
                              val.startLocation.x < max(44, geo.size.width - 44),
                              val.startLocation.x > 24 else { return }
                        let dx = val.translation.width
                        let dy = val.translation.height
                        guard abs(dx) > abs(dy) * 1.15 else { return }
                        if isRTL {
                            if dx > 0 { goNext(payload) } else { goPrev(payload) }
                        } else {
                            if dx < 0 { goNext(payload) } else { goPrev(payload) }
                        }
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    if zoomScale > 1.05 {
                        zoomScale = 1.0
                        lastZoomScale = 1.0
                    } else {
                        zoomScale = 2.2
                        lastZoomScale = 2.2
                    }
                }
            }
            .onTapGesture(count: 1) { location in
                let ratio = location.x / max(1, geo.size.width)
                if ratio < 0.28 {
                    if isRTL { goNext(payload) } else { goPrev(payload) }
                } else if ratio > 0.72 {
                    if isRTL { goPrev(payload) } else { goNext(payload) }
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) { hudVisible.toggle() }
                }
            }
            .onLongPressGesture(minimumDuration: 0.42, maximumDistance: 24) {
                enterManageMode()
            } onPressingChanged: { pressing in
                if context.source.kind == .localGallery {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isPressingForManage = pressing
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func topHud(_ payload: GalleryReaderPayload) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.12), in: Circle())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(payload.author.name)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text("\(payload.volume.name) · \(payload.images.count) 张")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }

            Spacer(minLength: 4)

            Menu {
                Section("阅读方式") {
                    ForEach(GalleryReadingMode.allCases) { m in
                        Button {
                            mode = m
                            UserDefaults.standard.set(m.rawValue, forKey: "feiniu_gallery_mode_\(context.source.id)")
                        } label: {
                            if mode == m {
                                Label(m.label, systemImage: "checkmark")
                            } else {
                                Text(m.label)
                            }
                        }
                    }
                }

                if mode == .strip {
                    Section("条漫显示") {
                        Button {
                            seamlessStrip.toggle()
                            UserDefaults.standard.set(seamlessStrip, forKey: "feiniu_gallery_seamless")
                        } label: {
                            Label("无缝衔接（零间距）", systemImage: seamlessStrip ? "checkmark.circle.fill" : "circle")
                        }

                        Button {
                            showDateDividers.toggle()
                            UserDefaults.standard.set(showDateDividers, forKey: "feiniu_gallery_dates")
                        } label: {
                            Label("显示日期分割", systemImage: showDateDividers ? "checkmark.circle.fill" : "circle")
                        }
                    }
                }
            } label: {
                Text(mode.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.14), in: Capsule())
            }

            Menu {
                ForEach(payload.allVolumes) { v in
                    Button {
                        Task { await loadVolume(v, targetIndex: 0) }
                    } label: {
                        HStack {
                            Text("\(v.name) (\(v.imageCount))")
                            if v.id == payload.volume.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(payload.volume.name)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.12), in: Capsule())
            }

            if context.source.kind == .localGallery {
                Button {
                    enterManageMode()
                } label: {
                    Text("管理")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.16), in: Capsule())
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func bottomActionDock(_ payload: GalleryReaderPayload) -> some View {
        HStack(spacing: 10) {
            if context.source.kind == .localGallery {
                Button {
                    Task { await performSetCover(payload) }
                } label: {
                    Label("设为封面", systemImage: "photo.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
            }

            Button {
                Task { await performSaveCurrentImage() }
            } label: {
                Label("保存到相册", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
        }
        .foregroundStyle(.white)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.22), lineWidth: 1))
        .padding(.bottom, 10)
    }

    private func bottomHud(_ payload: GalleryReaderPayload) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    if let pv = payload.prevVolume {
                        Task { await loadVolume(pv, targetIndex: 0, toast: "切换至 · \(pv.name)") }
                    }
                } label: {
                    Text("上一卷")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(payload.prevVolume == nil ? 0.05 : 0.14), in: Capsule())
                }
                .disabled(payload.prevVolume == nil)

                Slider(
                    value: Binding(
                        get: { Double(currentIndex + 1) },
                        set: { val in
                            let idx = max(0, min(Int(val) - 1, max(0, payload.images.count - 1)))
                            updateIndex(idx, payload: payload)
                        }
                    ),
                    in: 1...Double(max(1, payload.images.count)),
                    step: 1
                )
                .tint(.cyan)

                Button {
                    if let nv = payload.nextVolume {
                        Task { await loadVolume(nv, targetIndex: 0, toast: "切换至 · \(nv.name)") }
                    }
                } label: {
                    Text("下一卷")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(payload.nextVolume == nil ? 0.05 : 0.14), in: Capsule())
                }
                .disabled(payload.nextVolume == nil)
            }

            HStack {
                Text("\(currentIndex + 1) / \(max(1, payload.images.count))")
                Spacer()
                Text(currentImage?.dateLabel ?? currentImage?.name ?? "")
                    .foregroundStyle(.cyan)
                    .lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func manageGridView(_ payload: GalleryReaderPayload) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("批量管理 · 已选 \(selectedIds.count) 张")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Spacer()
                Button("完成") {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                        isManaging = false
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.cyan)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(Array(payload.images.enumerated()), id: \.element.id) { idx, img in
                            let isSel = selectedIds.contains(img.id)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                    if isSel { selectedIds.remove(img.id) }
                                    else { selectedIds.insert(img.id) }
                                }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    GalleryThumbView(url: img.thumbURL ?? img.imageURL, authHeaders: authHeaders, aspectRatio: 3.0 / 4.0)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(isSel ? Color.red : Color.white.opacity(0.14), lineWidth: isSel ? 2.5 : 1)
                                        )

                                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(isSel ? .red : .white.opacity(0.85))
                                        .shadow(color: .black.opacity(0.7), radius: 3)
                                        .padding(6)

                                    VStack {
                                        Spacer()
                                        HStack {
                                            Text("#\(idx + 1)")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(.black.opacity(0.6), in: Capsule())
                                            Spacer()
                                        }
                                    }
                                    .padding(5)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                    .padding(10)
                }
                .onAppear {
                    if currentIndex < payload.images.count {
                        DispatchQueue.main.async {
                            proxy.scrollTo(currentIndex, anchor: .center)
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Button(selectedIds.count == payload.images.count ? "全不选" : "全选本卷") {
                    if selectedIds.count == payload.images.count {
                        selectedIds.removeAll()
                    } else {
                        selectedIds = Set(payload.images.map(\.id))
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.white.opacity(0.14), in: Capsule())

                Spacer()

                if selectedIds.count == 1, let onlyId = selectedIds.first,
                   let targetImg = payload.images.first(where: { $0.id == onlyId }) {
                    Button {
                        Task {
                            do {
                                try await store.client.setAuthorCover(source: context.source, authorId: payload.author.id, imageId: targetImg.id)
                                store.updateAuthorCoverLocal(authorId: payload.author.id, newCoverURL: targetImg.thumbURL)
                                showToast("已设为画师封面")
                            } catch {
                                showToast(error.localizedDescription)
                            }
                        }
                    } label: {
                        Text("设为封面")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(.blue.opacity(0.8), in: Capsule())
                    }
                }

                Button(role: .destructive) {
                    showDeleteAlert = true
                } label: {
                    Text("删除所选 (\(selectedIds.count))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(selectedIds.isEmpty ? Color.gray.opacity(0.4) : Color.red, in: Capsule())
                }
                .disabled(selectedIds.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func enterManageMode() {
        guard context.source.kind == .localGallery, !isManaging else { return }
        isPressingForManage = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        selectedIds.removeAll()
        if let cur = currentImage {
            selectedIds.insert(cur.id)
        }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            isManaging = true
        }
    }

    private func goNext(_ payload: GalleryReaderPayload) {
        zoomScale = 1.0
        lastZoomScale = 1.0
        if currentIndex + 1 < payload.images.count {
            updateIndex(currentIndex + 1, payload: payload)
        } else if let nv = payload.nextVolume {
            Task { await loadVolume(nv, targetIndex: 0, toast: "已进入下一卷 · \(nv.name)") }
        } else {
            showToast("已是最后一卷最后一张")
        }
    }

    private func goPrev(_ payload: GalleryReaderPayload) {
        zoomScale = 1.0
        lastZoomScale = 1.0
        if currentIndex > 0 {
            updateIndex(currentIndex - 1, payload: payload)
        } else if let pv = payload.prevVolume {
            Task { await loadVolume(pv, targetIndex: max(0, pv.imageCount - 1), toast: "返回上一卷 · \(pv.name)") }
        } else {
            showToast("已是第一张")
        }
    }

    private func updateIndex(_ idx: Int, payload: GalleryReaderPayload) {
        let clamped = max(0, min(idx, max(0, payload.images.count - 1)))
        currentIndex = clamped
        store.saveProgress(
            GalleryReadingProgress(
                sourceId: context.source.id,
                sourceName: context.source.name,
                authorId: payload.author.id,
                authorName: payload.author.name,
                volumeId: payload.volume.id,
                volumeName: payload.volume.name,
                imageIndex: clamped,
                updatedAt: Date().timeIntervalSince1970
            )
        )
        prefetchAround(clamped, images: payload.images)
    }

    private func prefetchAround(_ idx: Int, images: [GalleryImage]) {
        let candidates = [idx + 1, idx + 2, idx + 3, idx - 1].filter { $0 >= 0 && $0 < images.count }
        for p in candidates {
            let url = images[p].imageURL
            Task.detached(priority: .utility) {
                _ = await GalleryImagePipeline.shared.loadFullPageInMemory(url: url, authHeaders: authHeaders)
            }
        }
    }

    private func loadVolume(_ vol: GalleryVolume, targetIndex: Int, toast: String? = nil) async {
        isLoading = true
        errorMsg = nil
        do {
            let loaded = try await store.client.fetchReaderPayload(
                source: context.source,
                author: context.author,
                volume: vol,
                allVolumes: context.volumes
            )
            payload = loaded
            let clamped = max(0, min(targetIndex, max(0, loaded.images.count - 1)))
            currentIndex = clamped
            updateIndex(clamped, payload: loaded)
            isLoading = false
            if let toast { showToast(toast) }
        } catch {
            errorMsg = error.localizedDescription
            isLoading = false
        }
    }

    private func performSetCover(_ payload: GalleryReaderPayload) async {
        guard let img = currentImage else { return }
        do {
            try await store.client.setAuthorCover(source: context.source, authorId: payload.author.id, imageId: img.id)
            store.updateAuthorCoverLocal(authorId: payload.author.id, newCoverURL: img.thumbURL)
            showToast("已设为画师封面")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func performSaveCurrentImage() async {
        guard let img = currentImage else { return }
        guard let data = await GalleryImagePipeline.shared.fetchRawImageData(url: img.imageURL, authHeaders: authHeaders),
              let uiImg = UIImage(data: data) else {
            showToast("下载图片失败")
            return
        }
        UIImageWriteToSavedPhotosAlbum(uiImg, nil, nil, nil)
        showToast("已保存到系统相册")
    }

    private func performBatchDelete() async {
        guard var currentPayload = payload, !selectedIds.isEmpty else { return }
        let idsToDelete = Array(selectedIds)
        do {
            let deletedCount = try await store.client.deleteImages(source: context.source, imageIds: idsToDelete)
            currentPayload.images.removeAll { selectedIds.contains($0.id) }
            for _ in 0..<deletedCount {
                store.decrementAuthorCountLocal(authorId: currentPayload.author.id)
            }
            selectedIds.removeAll()
            isManaging = false
            showToast("已删除 \(deletedCount) 张图片")
            if currentPayload.images.isEmpty {
                if let nv = currentPayload.nextVolume {
                    await loadVolume(nv, targetIndex: 0, toast: "当前卷已空，已进入 · \(nv.name)")
                } else {
                    dismiss()
                }
                return
            }
            payload = currentPayload
            currentIndex = min(currentIndex, currentPayload.images.count - 1)
            updateIndex(currentIndex, payload: currentPayload)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ msg: String) {
        toastText = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toastText == msg { toastText = nil }
        }
    }
}
