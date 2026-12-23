import Charts
import SwiftUI

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week = "近 7 日"
    case year = "近 12 月"

    var id: String { rawValue }
}

struct ChartBucket: Identifiable {
    let id: String
    let label: String
    let minutes: Double
    let isCurrent: Bool
}

struct WatchStatsView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    @State private var summary: WatchSummary?
    @State private var period: StatsPeriod = .week
    @State private var isLoading = false

    private var totalLibraryBytes: Int64 {
        viewModel.allVideos.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
    }

    private var chartBuckets: [ChartBucket] {
        guard let summary else { return [] }
        let cal = Calendar.current
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"

        let map = Dictionary(
            summary.byDay.filter { !$0.date.isEmpty }.map { ($0.date, $0.seconds) },
            uniquingKeysWith: +
        )

        if period == .week {
            let weekSymbols = ["日", "一", "二", "三", "四", "五", "六"]
            return (0..<7).reversed().map { offset in
                let date = cal.date(byAdding: .day, value: -offset, to: now) ?? now
                let key = formatter.string(from: date)
                let weekday = cal.component(.weekday, from: date)
                let secs = map[key] ?? 0
                return ChartBucket(
                    id: key,
                    label: "周\(weekSymbols[max(0, min(6, weekday - 1))])",
                    minutes: Double(secs) / 60.0,
                    isCurrent: offset == 0
                )
            }
        } else {
            let monthFormatter = DateFormatter()
            monthFormatter.dateFormat = "yyyy-MM"
            return (0..<12).reversed().map { offset in
                let date = cal.date(byAdding: .month, value: -offset, to: now) ?? now
                let prefix = monthFormatter.string(from: date)
                let monthNum = cal.component(.month, from: date)
                let secs = summary.byDay
                    .filter { $0.date.hasPrefix(prefix) }
                    .reduce(0) { $0 + $1.seconds }
                return ChartBucket(
                    id: prefix,
                    label: "\(monthNum)月",
                    minutes: Double(secs) / 60.0,
                    isCurrent: offset == 0
                )
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroMetricsGrid

                    chartCard

                    folderBreakdownCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.06).ignoresSafeArea())
            .navigationTitle("观影与库统计")
            .task {
                await loadSummary()
            }
            .refreshable {
                await loadSummary()
            }
        }
    }

    private var heroMetricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            metricTile(
                title: "累计观看时长",
                value: NASFormatters.formatWatchTime(summary?.totalSeconds ?? 0),
                icon: "clock.fill",
                tint: .pink
            )
            metricTile(
                title: "已阅视频数",
                value: "\(summary?.totalCount ?? 0) 部",
                icon: "play.circle.fill",
                tint: .cyan
            )
            metricTile(
                title: "飞牛媒体库总量",
                value: "\(viewModel.allVideos.count) 部",
                icon: "externaldrive.fill",
                tint: .indigo
            )
            metricTile(
                title: "库占用容量",
                value: NASFormatters.formatBytes(totalLibraryBytes),
                icon: "internaldrive.fill",
                tint: .mint
            )
        }
    }

    private func metricTile(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 0.5)
        )
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("观看趋势（分钟）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Picker("周期", selection: $period) {
                    ForEach(StatsPeriod.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            if isLoading && summary == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart(chartBuckets) { bucket in
                    BarMark(
                        x: .value("时间", bucket.label),
                        y: .value("分钟", max(0.2, bucket.minutes))
                    )
                    .foregroundStyle(
                        bucket.isCurrent
                            ? AnyShapeStyle(Color.accentColor.gradient)
                            : AnyShapeStyle(Color.cyan.opacity(0.55).gradient)
                    )
                    .cornerRadius(6)
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: 170)
            }
        }
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 0.5)
        )
    }

    private var folderBreakdownCard: some View {
        let folders = viewModel.availableFolders.filter { $0.name != "全部" }
        let total = max(1, viewModel.allVideos.count)

        return VStack(alignment: .leading, spacing: 12) {
            Text("目录分布")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)

            if folders.isEmpty {
                Text("连接飞牛 NAS 后将自动展示各目录视频数量分布")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.45))
            } else {
                ForEach(folders.prefix(8), id: \.name) { folder in
                    VStack(spacing: 6) {
                        HStack {
                            Label(folder.name, systemImage: "folder.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer()
                            Text("\(folder.count) 部")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.1))
                                Capsule()
                                    .fill(LinearGradient(colors: [Color.accentColor, .cyan], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(6, geo.size.width * CGFloat(folder.count) / CGFloat(total)))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 0.5)
        )
    }

    private func loadSummary() async {
        isLoading = true
        defer { isLoading = false }
        summary = try? await viewModel.api.fetchWatchSummary(baseURL: viewModel.baseURL)
    }
}
