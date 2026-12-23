import SwiftUI

struct TriPickSettingsView: View {
    @EnvironmentObject private var viewModel: TriPickViewModel
    @Environment(\.openURL) private var openURL

    @State private var draftURL: String = ""
    @State private var isTesting = false
    @State private var statusMessage: String?

    @State private var isCheckingUpdate = false
    @State private var latestRelease: GitHubReleaseInfo?
    @State private var updateStatusText: String?
    @State private var hasNewerRelease = false

    private let updateChecker = GitHubUpdateChecker()

    var body: some View {
        NavigationStack {
            Form {
                VideoServerProfilesSection(
                    title: "已保存的 TriPick 服务器",
                    placeholderURL: TriPickDefaults.defaultBaseURL,
                    profiles: viewModel.serverProfiles,
                    activeID: viewModel.activeProfileID,
                    onSelect: { prof in
                        Task { await viewModel.selectServerProfile(prof) }
                    },
                    onUpsert: { prof in
                        Task { await viewModel.upsertServerProfile(prof) }
                    },
                    onDelete: { prof in
                        Task { await viewModel.deleteServerProfile(prof) }
                    }
                )

                Section {
                    HStack {
                        Image(systemName: "server.rack")
                            .foregroundStyle(Color.accentColor)
                        TextField("http://192.168.1.100:8765", text: $draftURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    HStack {
                        Button {
                            Task { await testAndSave() }
                        } label: {
                            HStack(spacing: 6) {
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle.fill")
                                }
                                Text("保存并探测连接")
                            }
                        }
                        .disabled(isTesting)

                        Spacer()

                        if let ms = viewModel.latencyMs {
                            HStack(spacing: 4) {
                                Circle().fill(.green).frame(width: 7, height: 7)
                                Text("\(ms) ms")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let health = viewModel.healthInfo {
                        LabeledContent("代理通道", value: health.proxy == true ? "已启用" : "直连")
                        LabeledContent("NAS 已缓存视频", value: "\(health.cached ?? 0) 部")
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("飞牛 TriPick 服务")
                } footer: {
                    Text("连接本地 TriPick 容器（http://192.168.1.100:8765），支持远程穿透地址。")
                }

                Section("播放器设置") {
                    Picker("默认画面比例", selection: Binding(
                        get: { viewModel.aspectMode },
                        set: { viewModel.aspectMode = $0 }
                    )) {
                        ForEach(TriPickAspectMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }

                Section {
                    LabeledContent("当前版本", value: "v\(GitHubUpdateChecker.currentAppVersion) (\(GitHubUpdateChecker.currentBuildNumber))")

                    LabeledContent("GitHub 仓库") {
                        TextField("wnxdzh/FeiNiuPlay-iOS", text: $viewModel.githubUpdateRepo)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    SecureField("只读 Token（仅私有仓库需要）", text: $viewModel.githubUpdateToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await checkForUpdates() }
                    } label: {
                        HStack {
                            Label("检查 GitHub 最新版本", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            if isCheckingUpdate { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isCheckingUpdate)

                    if let updateStatusText {
                        Text(updateStatusText)
                            .font(.footnote)
                            .foregroundStyle(hasNewerRelease ? .green : .secondary)
                    }

                    if let release = latestRelease {
                        if let body = release.body, !body.isEmpty {
                            Text(body)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(6)
                        }

                        if let ipa = release.ipaAsset,
                           let ipaURL = URL(string: ipa.browserDownloadURL) {
                            Button {
                                openURL(ipaURL)
                            } label: {
                                Label("下载 \(ipa.name)（\(TriPickFormatters.formatBytes(ipa.size))）", systemImage: "safari")
                            }

                            if let trollURL = GitHubUpdateChecker.trollStoreInstallURL(for: ipa.browserDownloadURL) {
                                Button {
                                    openURL(trollURL)
                                } label: {
                                    Label("用巨魔 (TrollStore) 一键覆盖升级", systemImage: "wand.and.stars")
                                }
                            }
                        } else if let pageURL = URL(string: release.htmlURL) {
                            Button {
                                openURL(pageURL)
                            } label: {
                                Label("前往 GitHub Release 页面", systemImage: "safari")
                            }
                        }
                    }
                } header: {
                    Text("应用更新 (GitHub Releases)")
                } footer: {
                    Text("因 iOS 系统签名限制，App 无法在应用内免安装热更新二进制代码；点击可直达新版 IPA 下载或唤起巨魔覆盖升级（收藏与配置均会保留）。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
            .navigationTitle("设置")
            .safeAreaInset(edge: .bottom) {
                Spacer().frame(height: 82)
            }
            .onAppear {
                draftURL = viewModel.baseURL
            }
        }
    }

    private func testAndSave() async {
        isTesting = true
        statusMessage = nil
        let normalized = TriPickFormatters.normalizeBaseURL(draftURL)
        draftURL = normalized
        do {
            let res = try await viewModel.api.fetchHealth(baseURL: normalized)
            statusMessage = "连接正常 · 延迟 \(res.latencyMs) ms · 已缓存 \(res.health.cached ?? 0) 部"
            await viewModel.updateServerURL(normalized)
        } catch {
            statusMessage = "连接失败：\(error.localizedDescription)"
        }
        isTesting = false
    }

    private func checkForUpdates() async {
        isCheckingUpdate = true
        updateStatusText = nil
        hasNewerRelease = false
        defer { isCheckingUpdate = false }
        do {
            let release = try await updateChecker.fetchLatestRelease(
                repo: viewModel.githubUpdateRepo,
                token: viewModel.githubUpdateToken
            )
            latestRelease = release
            let newer = AppVersionComparator.isNewer(release.tagName, than: GitHubUpdateChecker.currentAppVersion)
            hasNewerRelease = newer
            updateStatusText = newer
                ? "发现新版本：\(release.tagName)（当前 v\(GitHubUpdateChecker.currentAppVersion)）"
                : "当前已是最新版本（线上最新 \(release.tagName)）"
        } catch {
            latestRelease = nil
            updateStatusText = error.localizedDescription
        }
    }
}
