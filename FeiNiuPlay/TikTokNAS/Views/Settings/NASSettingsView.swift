import SwiftUI

struct NASSettingsView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.openURL) private var openURL

    @State private var draftURL: String = ""
    @State private var isTesting = false
    @State private var pingResultText: String?
    @State private var isScanning = false
    @State private var smbSettings: SmbSettings = .empty
    @State private var smbLoaded = false
    @State private var isSavingSmb = false

    @State private var isCheckingUpdate = false
    @State private var latestRelease: GitHubReleaseInfo?
    @State private var updateStatusText: String?
    @State private var hasNewerRelease = false

    private let updateChecker = GitHubUpdateChecker()

    var body: some View {
        NavigationStack {
            Form {
                VideoServerProfilesSection(
                    title: "已保存的 NAS 片库服务器",
                    placeholderURL: NASDefaults.defaultBaseURL,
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
                        TextField("http://192.168.1.100:13000", text: $draftURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    HStack {
                        Button {
                            Task { await testAndSaveServer() }
                        } label: {
                            HStack(spacing: 6) {
                                if isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle.fill")
                                }
                                Text("保存并测试连接")
                            }
                        }
                        .disabled(isTesting)

                        Spacer()

                        if let ms = viewModel.connectionLatencyMs {
                            HStack(spacing: 4) {
                                Circle().fill(.green).frame(width: 7, height: 7)
                                Text("\(ms) ms")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let pingResultText {
                        Text(pingResultText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("飞牛 fnOS 服务连接")
                } footer: {
                    Text("默认连接本地 NAS 短视频容器（http://192.168.1.100:13000），若配合内网穿透也可在此填入远程地址。")
                }

                Section("音画与播放引擎") {
                    Picker("默认画面比例", selection: Binding(
                        get: { viewModel.aspectMode },
                        set: { viewModel.aspectMode = $0 }
                    )) {
                        ForEach(VideoAspectMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Toggle("自动恢复上次观看进度", isOn: $viewModel.autoResumeHistory)
                    Toggle("启动时随机推荐视频", isOn: $viewModel.defaultShuffleFeed)
                }

                Section("媒体库维护") {
                    Button {
                        Task { await triggerQuickScan() }
                    } label: {
                        HStack {
                            Label("立即扫描新入库视频", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if isScanning {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isScanning)

                    NavigationLink {
                        DedupManagerView()
                            .environmentObject(viewModel)
                    } label: {
                        Label("重复视频清理与回收站", systemImage: "sparkles.rectangle.stack")
                    }
                }

                Section("NAS 服务端目录 / SMB 数据源") {
                    Picker("视频源模式", selection: $smbSettings.enabled) {
                        Text("容器本地挂载").tag(false)
                        Text("SMB 网络共享").tag(true)
                    }

                    if !smbSettings.enabled {
                        LabeledContent("容器视频目录") {
                            TextField("/videos", text: $smbSettings.videoDir)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    } else {
                        TextField("SMB 主机 (如 192.168.1.100)", text: $smbSettings.host)
                            .textInputAutocapitalization(.never)
                        TextField("共享名 (如 videos)", text: $smbSettings.share)
                            .textInputAutocapitalization(.never)
                        TextField("子路径 (可选)", text: $smbSettings.path)
                            .textInputAutocapitalization(.never)
                        TextField("用户名", text: $smbSettings.username)
                            .textInputAutocapitalization(.never)
                        SecureField("密码（留空则保持不变）", text: $smbSettings.password)
                    }

                    Button {
                        Task { await saveSmbAndScan() }
                    } label: {
                        HStack {
                            Text("保存服务端目录配置并重扫")
                            Spacer()
                            if isSavingSmb {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isSavingSmb || !smbLoaded)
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
                        Task { await checkForGitHubUpdates() }
                    } label: {
                        HStack {
                            Label("检查 GitHub 最新版本", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            if isCheckingUpdate {
                                ProgressView().controlSize(.small)
                            }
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
                                Label("下载 \(ipa.name)（\(NASFormatters.formatBytes(ipa.size))）", systemImage: "safari")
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
                    Text("因 iOS 系统签名限制，App 无法在应用内免安装热更新二进制代码；点击可直达新版 IPA 下载或唤起巨魔覆盖升级（配置与收藏均会保留）。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.04, green: 0.04, blue: 0.06).ignoresSafeArea())
            .navigationTitle("飞牛设置")
            .safeAreaInset(edge: .bottom) {
                Spacer().frame(height: 82)
            }
            .onAppear {
                draftURL = viewModel.baseURL
                Task { await loadSmbSettings() }
            }
        }
    }

    private func testAndSaveServer() async {
        isTesting = true
        pingResultText = nil
        let normalized = NASFormatters.normalizeBaseURL(draftURL)
        draftURL = normalized
        do {
            let result = try await viewModel.api.pingServer(baseURL: normalized)
            pingResultText = "连接成功：共发现 \(result.videoCount) 部视频，响应延迟 \(result.latencyMs) ms"
            await viewModel.updateServerURL(normalized)
        } catch {
            pingResultText = "连接失败：\(error.localizedDescription)"
        }
        isTesting = false
    }

    private func triggerQuickScan() async {
        isScanning = true
        defer { isScanning = false }
        do {
            try await viewModel.api.triggerScan(baseURL: viewModel.baseURL)
            viewModel.showToast("已通知飞牛后台扫描新视频")
        } catch {
            viewModel.showToast("触发扫描失败：\(error.localizedDescription)")
        }
    }

    private func loadSmbSettings() async {
        if let loaded = try? await viewModel.api.fetchSmbSettings(baseURL: viewModel.baseURL) {
            var clean = loaded
            clean.password = ""
            smbSettings = clean
            smbLoaded = true
        }
    }

    private func saveSmbAndScan() async {
        isSavingSmb = true
        defer { isSavingSmb = false }
        do {
            try await viewModel.api.saveAndScanSmbSettings(baseURL: viewModel.baseURL, settings: smbSettings)
            viewModel.showToast("已保存数据源并启动后台扫描")
        } catch {
            viewModel.showToast("保存失败：\(error.localizedDescription)")
        }
    }

    private func checkForGitHubUpdates() async {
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
            let newer = AppVersionComparator.isNewer(
                release.tagName,
                than: GitHubUpdateChecker.currentAppVersion
            )
            hasNewerRelease = newer
            if newer {
                updateStatusText = "发现新版本：\(release.tagName)（当前 v\(GitHubUpdateChecker.currentAppVersion)）"
            } else {
                updateStatusText = "当前已是最新版本（线上最新 \(release.tagName)）"
            }
        } catch {
            latestRelease = nil
            updateStatusText = error.localizedDescription
        }
    }
}
