import SwiftUI
import UIKit
import WidgetKit

struct SimpleNowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NowPlayingWidgetConstants.simpleWidgetKind, provider: NowPlayingWidgetProvider()) { entry in
            SimpleNowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("简约正在播放")
        .description("以简洁卡片展示当前歌曲的封面、歌名与歌手，可放在主屏幕小号或中号位置。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct SimpleNowPlayingWidgetView: View {
    let entry: NowPlayingWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var track: NowPlayingWidgetTrack? { entry.snapshot.current }
    private var image: UIImage? { Self.loadImage(fileName: track?.artworkFileName) }
    private var palette: SimpleWidgetPalette { SimpleWidgetPalette(backdrop: track?.backdrop) }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallLayout
            } else {
                mediumLayout
            }
        }
        .containerBackground(for: .widget) {
            ZStack {
                LinearGradient(colors: [palette.top, palette.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [palette.glow, .clear], center: UnitPoint(x: 0.08, y: 0.0),
                               startRadius: 0, endRadius: 230)
            }
        }
    }

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 0) {
            artwork(side: 58, cornerRadius: 13)
            Spacer(minLength: 8)
            Text(displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
            Text(displayArtist)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
    }

    private var mediumLayout: some View {
        HStack(spacing: 15) {
            artwork(side: 88, cornerRadius: 18)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: statusSymbol)
                        .font(.system(size: 10, weight: .bold))
                    Text(statusText)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                }
                .foregroundStyle(.white.opacity(0.68))
                Text(displayTitle)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.76)
                    .padding(.top, 5)
                Text(displayArtist)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(1)
                    .padding(.top, 3)
                Spacer(minLength: 6)
                Text("ARIA")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.8)
                    .foregroundStyle(.white.opacity(0.42))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
    }

    @ViewBuilder
    private func artwork(side: CGFloat, cornerRadius: CGFloat) -> some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [palette.glow.opacity(0.9), palette.top],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 5)
    }

    private var displayTitle: String {
        guard let track else { return "未在播放" }
        return track.title.isEmpty ? "未知歌曲" : track.title
    }

    private var displayArtist: String {
        guard let track else { return "打开 Aria 播放歌曲" }
        return track.artist.isEmpty ? "未知艺人" : track.artist
    }

    private var statusText: String {
        if track == nil { return "ARIA" }
        if entry.snapshot.sourceKind != .queue { return "为你推荐" }
        return entry.snapshot.isPlaying == false ? "已暂停" : "正在播放"
    }

    private var statusSymbol: String {
        if track == nil { return "music.note" }
        if entry.snapshot.sourceKind != .queue { return "sparkles" }
        return entry.snapshot.isPlaying == false ? "pause.fill" : "waveform"
    }

    private static func loadImage(fileName: String?) -> UIImage? {
        guard let url = NowPlayingWidgetStore.artworkFileURL(named: fileName),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
}

private struct SimpleWidgetPalette {
    let glow: Color
    let top: Color
    let bottom: Color

    init(backdrop: NowPlayingWidgetBackdrop?) {
        guard let backdrop else {
            glow = Color(red: 0.36, green: 0.34, blue: 0.72).opacity(0.9)
            top = Color(red: 0.17, green: 0.17, blue: 0.30)
            bottom = Color(red: 0.08, green: 0.08, blue: 0.15)
            return
        }
        let uiColor = UIColor(
            red: min(max(backdrop.red, 0), 1),
            green: min(max(backdrop.green, 0), 1),
            blue: min(max(backdrop.blue, 0), 1),
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 1
        uiColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let effectiveSat = saturation < 0.08 ? min(max(saturation * 0.5, 0.28), 0.55) : min(max(saturation * 1.05, 0.45), 0.86)
        let glowBrightness = min(max(brightness * 0.9, 0.42), 0.68)
        let topBrightness = min(max(brightness * 0.52, 0.20), 0.34)
        let bottomBrightness = min(max(brightness * 0.28, 0.09), 0.18)
        glow = Color(hue: Double(hue), saturation: Double(min(effectiveSat * 1.12, 0.92)), brightness: Double(glowBrightness)).opacity(0.88)
        top = Color(hue: Double(hue), saturation: Double(effectiveSat), brightness: Double(topBrightness))
        bottom = Color(hue: Double(hue), saturation: Double(effectiveSat * 0.9), brightness: Double(bottomBrightness))
    }
}
