import SwiftUI

struct ListeningStatsPage: View {
    var store: ListeningStatsStore = AppContainer.shared.listeningStats
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var confirmsReset = false

    private var summaryColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: sizeClass == .regular ? 4 : 2)
    }

    var body: some View {
        Form {
            Section("概览") {
                LazyVGrid(columns: summaryColumns, spacing: 12) {
                    StatTile(title: "听歌时长", value: ListeningStatsFormat.duration(store.totalSeconds),
                             systemImage: "clock")
                    StatTile(title: "播放次数", value: "\(store.totalPlays) 次", systemImage: "play.circle")
                    StatTile(title: "听过歌曲", value: "\(store.songCount) 首", systemImage: "music.note")
                    StatTile(title: "听过艺人", value: "\(store.artistCount) 位", systemImage: "music.microphone")
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }

            if store.isEmpty {
                Section {
                    ContentUnavailableView("暂无听歌数据", systemImage: "chart.bar.xaxis",
                                           description: Text("播放歌曲后，这里会统计你的收听时长与常听内容。"))
                }
            } else {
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

private struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
