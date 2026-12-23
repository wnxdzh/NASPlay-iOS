import SwiftUI
import UIKit

private struct SubTabScrollMetrics: Equatable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let containerHeight: CGFloat
}

struct CachedLibraryView: View {
    let heroNamespace: Namespace.ID
    @EnvironmentObject private var viewModel: TriPickViewModel
    @Environment(\.openURL) private var openURL

    @State private var searchText = ""

    private var filteredItems: [CachedVideoEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return viewModel.cacheItems }
        return viewModel.cacheItems.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.key.localizedCaseInsensitiveContains(q) ||
            ($0.file ?? "").localizedCaseInsensitiveContains(q) ||
            ($0.account ?? "").localizedCaseInsensitiveContains(q) ||
            ($0.tweet ?? "").localizedCaseInsensitiveContains(q) ||
            ($0.page ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    summaryCard

                    if viewModel.isLoadingCache && viewModel.cacheItems.isEmpty {
                        ProgressView("读取 NAS 缓存片库…")
                            .padding(.top, 48)
                    } else if filteredItems.isEmpty {
                        ContentUnavailableView(
                            searchText.isEmpty ? "NAS 缓存目录为空" : "未找到匹配的缓存视频",
                            systemImage: "externaldrive.badge.plus",
                            description: Text("在「发现」页卡片点「缓存 NAS」即可将视频高速保存到飞牛本地，实现毫秒拖动实时预览。")
                        )
                        .padding(.top, 36)
                    } else {
                        let playableList = filteredItems.map { $0.toPlayableItem() }
                        LazyVStack(spacing: 10) {
                            ForEach(Array(zip(filteredItems, playableList)), id: \.0.id) { entry, playable in
                                let heroID = "cache-\(entry.key)"
                                cacheRow(entry: entry, playable: playable, playableList: playableList, heroID: heroID)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .matchedTransitionSource(id: heroID, in: heroNamespace)
                                    .contextMenu {
                                        if let origin = entry.bestOriginURL, let url = URL(string: origin) {
                                            Button {
                                                openURL(url)
                                            } label: {
                                                Label(entry.hasTweetOrigin ? "打开原推特" : "打开来源网页", systemImage: "safari")
                                            }
                                            Button {
                                                UIPasteboard.general.string = origin
                                                viewModel.showToast("已复制出处链接")
                                            } label: {
                                                Label("复制出处链接", systemImage: "doc.on.doc")
                                            }
                                        }
                                        Button {
                                            UIPasteboard.general.string = entry.key
                                            viewModel.showToast("已复制视频 ID：\(entry.key)")
                                        } label: {
                                            Label("复制文件 ID", systemImage: "number")
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
            .navigationTitle("NAS 本地缓存")
            .onScrollGeometryChange(for: SubTabScrollMetrics.self) { geo in
                SubTabScrollMetrics(
                    offsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    containerHeight: geo.containerSize.height
                )
            } action: { oldVal, newVal in
                viewModel.handleScrollChange(
                    oldOffset: oldVal.offsetY,
                    newOffset: newVal.offsetY,
                    contentHeight: newVal.contentHeight,
                    containerHeight: newVal.containerHeight
                )
            }
            .searchable(text: $searchText, prompt: "搜索作者、视频 ID 或出处")
            .refreshable {
                await viewModel.loadCacheList()
            }
            .task {
                await viewModel.loadCacheList()
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "externaldrive.fill.badge.checkmark")
                .font(.system(size: 26))
                .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.54))
                .frame(width: 50, height: 50)
                .background(Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("\(viewModel.cacheItems.count) 部本地高清缓存 · \(TriPickFormatters.formatBytes(viewModel.totalCachedBytes))")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Text("局域网直连 \(viewModel.cacheDirPath) · 支持实时拖动画面预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .padding(.horizontal, 14)
    }

    private func cacheRow(
        entry: CachedVideoEntry,
        playable: TriPickItem,
        playableList: [TriPickItem],
        heroID: String
    ) -> some View {
        let displayTitle: String = {
            if !entry.title.isEmpty { return entry.title }
            if let acct = entry.account, !acct.isEmpty { return "@\(acct)" }
            return entry.file ?? entry.key
        }()

        return HStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.openCard(playable, in: playableList, heroSourceID: heroID, playlistSource: .cached)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.14, green: 0.17, blue: 0.25), Color(red: 0.08, green: 0.10, blue: 0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .frame(width: 64, height: 64)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            Text(entry.source.uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.white.opacity(0.1), in: Capsule())

                            Text(TriPickFormatters.formatBytes(entry.size))
                                .monospacedDigit()

                            let rel = TriPickFormatters.relativeTimeString(fromUnix: entry.addedAt)
                            if !rel.isEmpty {
                                Text("· \(rel)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let origin = entry.bestOriginURL, let originURL = URL(string: origin) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    openURL(originURL)
                } label: {
                    Label(entry.hasTweetOrigin ? "原推" : "出处", systemImage: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(entry.hasTweetOrigin ? Color.accentColor : .white.opacity(0.82))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.trailing, 4)
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.07), lineWidth: 0.5))
    }
}
