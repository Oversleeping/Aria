import Charts
import SwiftUI

struct ListeningStatsPage: View {
    var store: ListeningStatsStore = AppContainer.shared.listeningStats
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var confirmsReset = false
    @State private var trendRange = TrendRange.week

    private enum TrendRange: String, CaseIterable, Identifiable {
        case week, month

        var id: Self { self }

        var title: String {
            switch self {
            case .week: "本周"
            case .month: "近 30 天"
            }
        }

        var dayCount: Int {
            switch self {
            case .week: 7
            case .month: 30
            }
        }
    }

    private var summaryColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: sizeClass == .regular ? 4 : 2)
    }

    var body: some View {
        Form {
            Section("概览") {
                LazyVGrid(columns: summaryColumns, spacing: 12) {
                    StatTile(title: "听歌时长", systemImage: "clock") {
                        RollingDurationText(seconds: store.totalSeconds)
                    }
                    StatTile(title: "播放次数", systemImage: "play.circle") {
                        RollingNumberText(value: store.totalPlays, suffix: "次")
                    }
                    StatTile(title: "听过歌曲", systemImage: "music.note") {
                        RollingNumberText(value: store.songCount, suffix: "首")
                    }
                    StatTile(title: "听过艺人", systemImage: "music.microphone") {
                        RollingNumberText(value: store.artistCount, suffix: "位")
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }

            if store.isEmpty {
                Section {
                    ContentUnavailableView("暂无听歌数据", systemImage: "chart.bar.xaxis",
                                           description: Text("播放歌曲后，这里会统计你的收听时长与常听内容。"))
                }
            } else {
                let points = store.dailyPoints(days: trendRange.dayCount)
                Section {
                    Picker("统计范围", selection: $trendRange) {
                        ForEach(TrendRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))

                    HStack(spacing: 16) {
                        TrendSummaryMetric(title: "听歌时长") {
                            RollingDurationText(seconds: points.reduce(0) { $0 + $1.seconds })
                        }
                        TrendSummaryMetric(title: "播放次数") {
                            RollingNumberText(value: points.reduce(0) { $0 + $1.plays }, suffix: "次")
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))

                    ListeningTrendChart(points: points)
                        .frame(height: 170)
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
                } header: {
                    Text("听歌趋势")
                } footer: {
                    Text("按本机每日记录的播放时长统计。")
                }

                let songs = Array(store.topSongs.prefix(10))
                if !songs.isEmpty {
                    Section("最常听的歌曲") {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                            RankedStatRow(rank: index + 1, title: song.title,
                                          subtitle: song.artist.isEmpty ? song.album : song.artist,
                                          detail: detail(playCount: song.playCount, seconds: song.seconds))
                        }
                    }
                }
                let artists = Array(store.topArtists.prefix(10))
                if !artists.isEmpty {
                    Section("最常听的艺人") {
                        ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                            RankedStatRow(rank: index + 1, title: artist.name, subtitle: nil,
                                          detail: detail(playCount: artist.playCount, seconds: artist.seconds))
                        }
                    }
                }
                Section {
                    Button("清除统计数据", role: .destructive) { confirmsReset = true }
                        .accessibilityIdentifier("stats.reset")
                } footer: {
                    Text("仅保存在本机，不包含登录信息。")
                }
            }
        }
        .navigationTitle("听歌统计")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("stats.page")
        .alert("清除听歌统计？", isPresented: $confirmsReset) {
            Button("清除", role: .destructive) { store.reset() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除本机记录的全部收听统计，此操作不可撤销。")
        }
    }

    private func detail(playCount: Int, seconds: Int) -> String {
        var parts: [String] = []
        if playCount > 0 { parts.append("\(playCount) 次") }
        parts.append(ListeningStatsFormat.duration(seconds))
        return parts.joined(separator: " · ")
    }
}

private struct TrendSummaryMetric<Value: View>: View {
    let title: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            value()
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ListeningTrendChart: View {
    let points: [ListeningStatsStore.DailyPoint]

    var body: some View {
        Chart(points) { point in
            let minutes = Double(point.seconds) / 60
            AreaMark(
                x: .value("日期", point.date, unit: .day),
                y: .value("分钟", minutes)
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(
                LinearGradient(
                    colors: [Color.accentColor.opacity(0.34), Color.accentColor.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            LineMark(
                x: .value("日期", point.date, unit: .day),
                y: .value("分钟", minutes)
            )
            .interpolationMethod(.catmullRom)
            .foregroundStyle(Color.accentColor)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            PointMark(
                x: .value("日期", point.date, unit: .day),
                y: .value("分钟", minutes)
            )
            .symbolSize(point.seconds > 0 ? 18 : 0)
            .foregroundStyle(Color.accentColor)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: points.count > 10 ? 5 : 1)) { _ in
                AxisGridLine().foregroundStyle(.clear)
                AxisTick().foregroundStyle(.secondary)
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.16))
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(Self.axisLabel(minutes: minutes))
                    }
                }
            }
        }
        .chartYScale(domain: 0...max(1, maxMinutes * 1.12))
        .animation(.snappy(duration: 0.4, extraBounce: 0.05), value: points)
        .accessibilityLabel("\(points.count) 天听歌时长趋势")
    }

    private var maxMinutes: Double {
        points.map { Double($0.seconds) / 60 }.max() ?? 0
    }

    private static func axisLabel(minutes: Double) -> String {
        let rounded = max(0, minutes)
        if rounded >= 60 {
            let hours = rounded / 60
            return hours >= 10 ? "\(Int(hours.rounded()))时" : String(format: "%.1f时", hours)
        }
        return "\(Int(rounded.rounded()))分"
    }
}

private struct StatTile<Value: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            value()
                .font(.title3.weight(.semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// NumberFlow 风格：数值变化时逐位滚动，首次出现从 0 过渡到实际值。
private struct RollingNumberText: View {
    let value: Int
    var suffix: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(displayed)")
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(displayed)))
            if !suffix.isEmpty {
                Text(suffix)
            }
        }
        .monospacedDigit()
        .animation(reduceMotion ? nil : .snappy(duration: 0.65, extraBounce: 0.06), value: displayed)
        .onAppear { displayed = value }
        .onChange(of: value) { _, newValue in displayed = newValue }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suffix.isEmpty ? "\(value)" : "\(value) \(suffix)")
    }
}

private struct RollingDurationText: View {
    let seconds: Int

    var body: some View {
        let totalMinutes = max(0, seconds) / 60
        if totalMinutes >= 60 {
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                RollingNumberText(value: hours, suffix: "小时")
                if minutes > 0 {
                    RollingNumberText(value: minutes, suffix: "分钟")
                }
            }
        } else if totalMinutes > 0 {
            RollingNumberText(value: totalMinutes, suffix: "分钟")
        } else {
            Text(seconds > 0 ? "不到 1 分钟" : "0 分钟")
        }
    }
}

private struct RankedStatRow: View {
    let rank: Int
    let title: String
    let subtitle: String?
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
