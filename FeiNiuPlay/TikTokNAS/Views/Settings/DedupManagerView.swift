import SwiftUI

struct DedupManagerView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    @State private var preview: DedupPreview?
    @State private var selectedIDs: Set<Int> = []
    @State private var isLoading = true
    @State private var isApplying = false
    @State private var isEmptyingTrash = false
    @State private var showApplyConfirm = false
    @State private var showTrashConfirm = false

    private var selectedBytes: Int64 {
        guard let preview else { return 0 }
        var sum: Int64 = 0
        for group in preview.groups {
            for item in group.remove where selectedIDs.contains(item.id) {
                sum += item.size ?? 0
            }
        }
        return sum
    }

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("正在比对视频哈希…")
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            } else if let preview {
                Section("扫描摘要") {
                    LabeledContent("重复视频组", value: "\(preview.groupCount) 组")
                    LabeledContent("可清理副本", value: "\(preview.removableCount) 个")
                    LabeledContent("预计释放空间", value: NASFormatters.formatBytes(preview.reclaimableBytes))
                }

                if !preview.groups.isEmpty {
                    Section("重复分组（自动保留最早入库版本）") {
                        ForEach(preview.groups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(group.label)
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("可省 \(NASFormatters.formatBytes(group.reclaimBytes))")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }

                                Label("保留：\(group.keep.fileName)", systemImage: "checkmark.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                ForEach(group.remove) { item in
                                    Button {
                                        if selectedIDs.contains(item.id) {
                                            selectedIDs.remove(item.id)
                                        } else {
                                            selectedIDs.insert(item.id)
                                        }
                                    } label: {
                                        HStack {
                                            Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(selectedIDs.contains(item.id) ? Color.accentColor : .secondary)
                                            Text(item.fileName)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(NASFormatters.formatBytes(item.size))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section {
                        Button(role: .destructive) {
                            showApplyConfirm = true
                        } label: {
                            HStack {
                                Spacer()
                                if isApplying {
                                    ProgressView().controlSize(.small)
                                }
                                Text("移入回收站（已选 \(selectedIDs.count) 项 · \(NASFormatters.formatBytes(selectedBytes))）")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(selectedIDs.isEmpty || isApplying)
                    }
                }

                Section("去重回收站") {
                    LabeledContent("回收站文件", value: "\(preview.trashFileCount) 个")
                    LabeledContent("占用空间", value: NASFormatters.formatBytes(preview.trashBytes))
                    if preview.trashFileCount > 0 {
                        Button(role: .destructive) {
                            showTrashConfirm = true
                        } label: {
                            HStack {
                                Text("永久清空回收站")
                                Spacer()
                                if isEmptyingTrash {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .disabled(isEmptyingTrash)
                    }
                }
            } else {
                ContentUnavailableView("无法读取去重信息", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle("重复视频清理")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadPreview() }
        .alert("确认移入回收站？", isPresented: $showApplyConfirm) {
            Button("取消", role: .cancel) {}
            Button("移入回收站", role: .destructive) {
                Task { await performApply() }
            }
        } message: {
            Text("将把选中的 \(selectedIDs.count) 个重复文件移入回收站，收藏与进度会自动合并到保留版本。")
        }
        .alert("永久清空回收站？", isPresented: $showTrashConfirm) {
            Button("取消", role: .cancel) {}
            Button("永久清空", role: .destructive) {
                Task { await performEmptyTrash() }
            }
        } message: {
            Text("此操作不可恢复，将彻底释放飞牛磁盘空间。")
        }
    }

    private func loadPreview() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await viewModel.api.fetchDedupPreview(baseURL: viewModel.baseURL) {
            preview = res
            var allRemovable = Set<Int>()
            for g in res.groups {
                for r in g.remove where !r.fileMissing {
                    allRemovable.insert(r.id)
                }
            }
            selectedIDs = allRemovable
        }
    }

    private func performApply() async {
        isApplying = true
        defer { isApplying = false }
        do {
            let res = try await viewModel.api.applyDedup(baseURL: viewModel.baseURL, ids: Array(selectedIDs))
            viewModel.showToast("已清理 \(res.removed) 项，释放 \(NASFormatters.formatBytes(res.reclaimedBytes))")
            await loadPreview()
            await viewModel.reloadLibrary(reshuffle: false)
        } catch {
            viewModel.showToast("清理失败：\(error.localizedDescription)")
        }
    }

    private func performEmptyTrash() async {
        isEmptyingTrash = true
        defer { isEmptyingTrash = false }
        do {
            _ = try await viewModel.api.emptyDedupTrash(baseURL: viewModel.baseURL)
            viewModel.showToast("回收站已清空")
            await loadPreview()
        } catch {
            viewModel.showToast("清空失败：\(error.localizedDescription)")
        }
    }
}
