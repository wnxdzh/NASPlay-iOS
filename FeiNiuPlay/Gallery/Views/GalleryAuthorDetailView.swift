import SwiftUI

struct GalleryAuthorDetailView: View {
    @Environment(\.dismiss) private var dismissDetail
    @ObservedObject var store: GalleryLibraryStore
    let source: GalleryPluginSource
    let author: GalleryAuthor
    @Binding var isInDetail: Bool

    @State private var volumes: [GalleryVolume] = []
    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var newestFirst = true
    @State private var navBarHidden = false
    @State private var lastOffsetY: CGFloat = 0
    @State private var readerLaunch: GalleryReaderLaunchContext?

    private var authHeaders: [String: String] {
        store.client.authHeaders(for: source)
    }

    private var displayedVolumes: [GalleryVolume] {
        newestFirst ? volumes : volumes.reversed()
    }

    private let twoColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heroHeader

                if isLoading {
                    ProgressView("加载分卷中...")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorMsg {
                    VStack(spacing: 10) {
                        Text(errorMsg)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    LazyVGrid(columns: twoColumns, spacing: 12) {
                        ForEach(displayedVolumes) { vol in
                            Button {
                                readerLaunch = GalleryReaderLaunchContext(
                                    source: source,
                                    author: author,
                                    volumes: volumes,
                                    initialVolume: vol,
                                    initialIndex: 0
                                )
                            } label: {
                                volumeCard(vol)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background {
            GalleryAmbientBackdrop(url: author.coverURL, authHeaders: authHeaders)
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
        .navigationTitle(author.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(navBarHidden ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(newestFirst ? "新卷在前" : "旧卷在前") {
                    newestFirst.toggle()
                }
                .font(.caption.weight(.semibold))
            }
        }
        .task { await load() }
        .onAppear { isInDetail = true }
        .onDisappear { isInDetail = false }
        .rightEdgeSwipeBack(isEnabled: readerLaunch == nil, idleHint: "左滑返回画师", releaseHint: "松手返回") {
            dismissDetail()
        }
        .fullScreenCover(item: $readerLaunch) { ctx in
            GalleryReaderView(store: store, context: ctx)
        }
    }

    private var heroHeader: some View {
        let prog = store.progressFor(sourceId: source.id, authorId: author.id)
        let progVol = prog.flatMap { p in volumes.first(where: { $0.id == p.volumeId }) }
        return HStack(spacing: 12) {
            GalleryThumbView(url: author.coverURL, authHeaders: authHeaders, aspectRatio: 3.0 / 4.0)
                .frame(width: 82)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.35), lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text(author.name)
                    .font(.headline.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text("\(volumes.isEmpty ? author.volumeCount : volumes.count) 卷 · \(author.imageCount) 张")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    if let first = displayedVolumes.first {
                        Button {
                            readerLaunch = GalleryReaderLaunchContext(
                                source: source,
                                author: author,
                                volumes: volumes,
                                initialVolume: first,
                                initialIndex: 0
                            )
                        } label: {
                            Text("从头看")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                    }

                    if let prog, let progVol {
                        Button {
                            readerLaunch = GalleryReaderLaunchContext(
                                source: source,
                                author: author,
                                volumes: volumes,
                                initialVolume: progVol,
                                initialIndex: prog.imageIndex
                            )
                        } label: {
                            Text("续看 · \(progVol.name)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.blue, in: Capsule())
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
    }

    private func volumeCard(_ vol: GalleryVolume) -> some View {
        VStack(spacing: 0) {
            GalleryThumbView(url: vol.coverURL, authHeaders: authHeaders, aspectRatio: 3.0 / 4.0)

            HStack {
                Text(vol.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(vol.imageCount) 张")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.32), lineWidth: 1))
        .shadow(color: .black.opacity(0.07), radius: 7, y: 3)
    }

    private func load() async {
        isLoading = true
        errorMsg = nil
        do {
            volumes = try await store.client.fetchVolumes(source: source, author: author)
            isLoading = false
        } catch {
            errorMsg = error.localizedDescription
            isLoading = false
        }
    }
}
