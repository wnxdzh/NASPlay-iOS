import SwiftUI

struct TriPickCardView: View {
    let item: TriPickItem
    let heroSourceID: String
    let heroNamespace: Namespace.ID
    let onOpen: () -> Void

    @EnvironmentObject private var viewModel: TriPickViewModel
    @Environment(\.openURL) private var openURL

    private var isFav: Bool { viewModel.isFavorited(item) }
    private var cacheState: CacheTaskState { viewModel.cacheState(for: item) }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                coverStage

                VStack(alignment: .leading, spacing: 6) {
                    Text(item.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                    metaRow

                    actionStrip
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .background(Color(red: 0.09, green: 0.10, blue: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
            )
        }
        .buttonStyle(CardPressButtonStyle())
        .matchedTransitionSource(id: heroSourceID, in: heroNamespace)
        .contextMenu {
            Button {
                onOpen()
            } label: {
                Label(item.isVideoPlayable ? "立即播放" : "查看详情", systemImage: item.isVideoPlayable ? "play.fill" : "doc.text.magnifyingglass")
            }

            if item.source == "pektino" || item.source == "twiclip" {
                Button {
                    Task { await viewModel.triggerCacheToNAS(item) }
                } label: {
                    Label(cacheState == .cached ? "已缓存在 NAS" : "缓存到飞牛 NAS", systemImage: "arrow.down.circle")
                }
            }

            Button {
                viewModel.toggleFavorite(item)
            } label: {
                Label(isFav ? "取消收藏" : "加入收藏", systemImage: isFav ? "heart.slash" : "heart")
            }

            if let urlStr = item.url, let url = URL(string: urlStr) {
                Button {
                    UIPasteboard.general.string = urlStr
                    viewModel.showToast("已复制原站链接")
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }

                Button {
                    openURL(url)
                } label: {
                    Label("在浏览器打开原站", systemImage: "safari")
                }
            }
        }
    }

    /// Strict bounded container: Color.aspectRatio(.fit) prevents image dimensions from overflowing grid columns!
    private var coverStage: some View {
        Color(red: 0.10, green: 0.12, blue: 0.17)
            .aspectRatio(0.78, contentMode: .fit)
            .overlay {
                TriPickCoverImage(
                    url: item.coverURL(baseURL: viewModel.baseURL, highRes: false),
                    fallbackLabel: item.sourceEnum.displayName,
                    contentMode: .fill
                )
            }
            .clipped()
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.22), .clear, .black.opacity(0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay {
                VStack {
                    HStack(alignment: .top, spacing: 4) {
                        if let badge = item.bestRankBadge {
                            rankPill(text: badge.text, rankValue: badge.rankValue)
                        }
                        Spacer(minLength: 4)
                        Text(item.sourceEnum.displayName)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(item.sourceEnum.badgeColor.opacity(0.9), in: Capsule())
                    }

                    Spacer()

                    HStack(alignment: .bottom, spacing: 4) {
                        if case .downloading(let pct) = cacheState {
                            bottomBadge("缓存 \(pct)%", tint: Color.cyan)
                        } else if cacheState == .cached {
                            bottomBadge("已缓存", tint: Color(red: 0.22, green: 0.85, blue: 0.54))
                        } else if item.source == "gofile", let date = item.date {
                            let rel = TriPickFormatters.relativeTimeString(from: date)
                            if !rel.isEmpty {
                                bottomBadge(rel)
                            }
                        } else if item.source == "linkex", let acct = item.account, !acct.isEmpty {
                            bottomBadge(acct)
                        }

                        Spacer(minLength: 4)

                        if item.isVideoPlayable, let dur = item.duration, dur > 0 {
                            bottomBadge(TriPickFormatters.formatDuration(dur), monospaced: true)
                        }
                    }
                }
                .padding(8)
            }
    }

    private func rankPill(text: String, rankValue: Int) -> some View {
        let bg: Color = switch rankValue {
        case 1: Color(red: 1.0, green: 0.78, blue: 0.22)
        case 2: Color(red: 0.78, green: 0.84, blue: 0.92)
        case 3: Color(red: 0.88, green: 0.55, blue: 0.34)
        default: Color.black.opacity(0.65)
        }
        let fg: Color = rankValue <= 3 ? .black : .white
        return Text(text)
            .font(.system(size: 10, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(fg)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(bg, in: Capsule())
    }

    private func bottomBadge(_ text: String, tint: Color? = nil, monospaced: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: monospaced ? .monospaced : .default))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background {
                if let tint {
                    Capsule().fill(tint.opacity(0.9))
                } else {
                    Capsule().fill(.black.opacity(0.68))
                }
            }
    }

    @ViewBuilder
    private var metaRow: some View {
        HStack(spacing: 8) {
            if item.source == "pektino" || item.source == "twiclip" {
                Label(TriPickFormatters.formatCount(item.views), systemImage: "eye")
                Label(TriPickFormatters.formatCount(item.likes), systemImage: "heart")
            } else if item.source == "gofile" {
                Label("\(item.fileCount ?? 0) 文件", systemImage: "doc")
                Text(TriPickFormatters.formatBytes(item.bytes))
            } else if item.source == "linkex" {
                Label("\(item.observedFiles ?? 0) 文件", systemImage: "doc")
                Text(TriPickFormatters.formatBytes(item.bytes))
            } else {
                Text(TriPickFormatters.formatBytes(item.bytes))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.white.opacity(0.54))
        .lineLimit(1)
    }

    private var actionStrip: some View {
        HStack(spacing: 6) {
            if item.source == "pektino" || item.source == "twiclip" {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await viewModel.triggerCacheToNAS(item) }
                } label: {
                    HStack(spacing: 4) {
                        switch cacheState {
                        case .cached:
                            Image(systemName: "checkmark.circle.fill")
                            Text("已缓存")
                        case .downloading(let pct):
                            ProgressView().controlSize(.mini).tint(.white)
                            Text("\(pct)%")
                        case .idle:
                            Image(systemName: "arrow.down.to.line")
                            Text("缓存 NAS")
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(cacheState == .cached ? Color(red: 0.22, green: 0.85, blue: 0.54) : .white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        cacheState == .cached
                            ? Color(red: 0.22, green: 0.85, blue: 0.54).opacity(0.14)
                            : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
            } else {
                Text("查看网盘")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.toggleFavorite(item)
            } label: {
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isFav ? Color(red: 1.0, green: 0.36, blue: 0.48) : .white.opacity(0.7))
                    .frame(width: 32, height: 30)
                    .background(
                        isFav ? Color(red: 1.0, green: 0.36, blue: 0.48).opacity(0.16) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }
}

private struct CardPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}
