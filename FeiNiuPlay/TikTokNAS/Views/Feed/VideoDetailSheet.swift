import SwiftUI

struct VideoDetailSheet: View {
    let video: VideoItem
    @EnvironmentObject private var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("基本信息") {
                    LabeledContent("标题", value: video.title)
                    LabeledContent("所属目录", value: video.folderName)
                    LabeledContent("视频 ID", value: "#\(video.id)")
                }

                Section("技术规格") {
                    LabeledContent("时长", value: video.formattedDuration)
                    LabeledContent("分辨率", value: video.resolution ?? "未知")
                    LabeledContent("视频编码", value: (video.codec ?? "未知").uppercased())
                    LabeledContent("文件体积", value: video.formattedSize)
                    LabeledContent("传输通道", value: video.hlsReady ? "HLS 分片流" : "Nginx 零拷贝直连 (Direct Range)")
                }

                if let path = video.path {
                    Section("NAS 存储路径") {
                        Text(path)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("媒体详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
