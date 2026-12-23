import SafariServices
import SwiftUI

private struct SafariPresentedURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct InAppSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredControlTintColor = UIColor(Color.accentColor)
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct TriPickDetailView: View {
    let item: TriPickItem

    @EnvironmentObject private var viewModel: TriPickViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = true
    @State private var files: [DetailFileEntry] = []
    @State private var postURL: String?
    @State private var detailPageURL: String?
    @State private var detailTags: [String] = []
    @State private var errorText: String?
    @State private var safariItem: SafariPresentedURL?
    @State private var rightEdgeDragX: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroCover

                    VStack(alignment: .leading, spacing: 14) {
                        Text(item.displayTitle)
                            .font(.title3.bold())
                            .foregroundStyle(.white)

                        HStack(spacing: 8) {
                            Text(item.sourceEnum.displayName)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(item.sourceEnum.badgeColor, in: Capsule())

                            if let acct = item.account, !acct.isEmpty {
                                Text(acct)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let date = item.date {
                                Text(TriPickFormatters.relativeTimeString(from: date))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if !detailTags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(detailTags, id: \.self) { tag in
                                        Text(tag)
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(.white.opacity(0.08), in: Capsule())
                                    }
                                }
                            }
                        }

                        statsStrip

                        actionButtons

                        Text("该来源为第三方网盘/外链索引（服务端无直连 MP4 流），点击上方或下方文件可直接通过内置浏览器观看或下载。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        if let thumbs = item.thumbs, thumbs.count > 1 {
                            Text("预览图")
                                .font(.headline)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(thumbs.prefix(8), id: \.self) { raw in
                                        TriPickCoverImage(
                                            url: TriPickItem(source: item.source, itemId: item.itemId, title: "", cover: raw).coverURL(baseURL: viewModel.baseURL, highRes: true),
                                            contentMode: .fill
                                        )
                                        .frame(width: 170, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                }
                            }
                        }

                        Text("文件列表（\(files.count)）")
                            .font(.headline)
                            .padding(.top, 4)

                        if isLoading {
                            HStack {
                                Spacer()
                                ProgressView("正在加载文件清单…")
                                Spacer()
                            }
                            .padding(.vertical, 24)
                        } else if let errorText {
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if files.isEmpty {
                            Text("暂无公开文件明细，请点击上方「应用内打开网盘」查看完整合集。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(files) { file in
                                    fileRow(file)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .sheet(item: $safariItem) { target in
                InAppSafariView(url: target.url)
                    .ignoresSafeArea()
            }
        }
        .offset(x: rightEdgeDragX * 0.42)
        .scaleEffect(1.0 - min(1.0, max(0.0, Double(-rightEdgeDragX) / 140.0)) * 0.06)
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    guard value.startLocation.x >= max(0, geo.size.width - 44),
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
                        dismiss()
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            rightEdgeDragX = 0
                        }
                    }
                }
        )
        .task {
            await loadDetail()
        }
        }
    }

    private var heroCover: some View {
        ZStack(alignment: .bottom) {
            Color(red: 0.08, green: 0.09, blue: 0.14)
                .frame(height: 260)
                .overlay {
                    TriPickCoverImage(
                        url: item.coverURL(baseURL: viewModel.baseURL, highRes: true),
                        fallbackLabel: item.sourceEnum.displayName,
                        contentMode: .fill
                    )
                }
                .clipped()

            LinearGradient(
                colors: [.clear, Color(red: 0.05, green: 0.06, blue: 0.09)],
                startPoint: .center,
                endPoint: .bottom
            )
            .frame(height: 110)
        }
    }

    private var statsStrip: some View {
        HStack(spacing: 10) {
            statBox(value: "\(item.fileCount ?? item.observedFiles ?? files.count)", label: "文件数")
            statBox(value: TriPickFormatters.formatBytes(item.bytes), label: "总容量")
            if let views = item.views {
                statBox(value: TriPickFormatters.formatCount(views), label: "浏览")
            }
            if let likes = item.likes {
                statBox(value: TriPickFormatters.formatCount(likes), label: "点赞")
            }
        }
    }

    private func statBox(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actionButtons: some View {
        let fav = viewModel.isFavorited(item)
        return HStack(spacing: 10) {
            if let urlStr = item.url, let url = URL(string: urlStr) {
                Button {
                    safariItem = SafariPresentedURL(url: url)
                } label: {
                    Label("应用内打开网盘", systemImage: "safari.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
            }

            if let extra = postURL ?? detailPageURL, let extraURL = URL(string: extra) {
                Button {
                    safariItem = SafariPresentedURL(url: extraURL)
                } label: {
                    Label("来源", systemImage: "link")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
            }

            Button {
                viewModel.toggleFavorite(item)
            } label: {
                Image(systemName: fav ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(fav ? Color(red: 1.0, green: 0.36, blue: 0.48) : .white)
                    .frame(width: 44, height: 42)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func fileRow(_ file: DetailFileEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: file.isVideo ? "film.fill" : "photo.fill")
                .foregroundStyle(file.isVideo ? Color.accentColor : .cyan)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayName)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(TriPickFormatters.formatBytes(file.bytes))\(file.available == false ? " · 已失效" : "")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let link = file.resolvedLink, let url = URL(string: link) {
                Button("打开") {
                    safariItem = SafariPresentedURL(url: url)
                }
                .font(.caption.bold())
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func loadDetail() async {
        isLoading = true
        defer { isLoading = false }
        do {
            if item.source == "gofile" {
                let d = try await viewModel.api.fetchGofileDetail(baseURL: viewModel.baseURL, id: item.itemId)
                files = d.files ?? []
                postURL = d.post
            } else if item.source == "linkex" {
                let d = try await viewModel.api.fetchLinkexDetail(baseURL: viewModel.baseURL, id: item.itemId)
                files = d.files ?? []
                detailTags = d.item?.tags ?? []
                detailPageURL = d.item?.primarySource?.detailURL
            }
        } catch {
            errorText = "加载详情失败：\(error.localizedDescription)"
        }
    }
}
