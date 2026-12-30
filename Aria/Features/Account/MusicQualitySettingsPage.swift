import SwiftUI

struct MusicQualitySettingsPage: View {
    @Bindable var music: NeteaseMusicStore
    var downloads: NeteaseDownloadStore? = nil
    @Environment(\.songRowPlayback) private var playback

    var body: some View {
        Form {
            Section("流播放音质") {
                qualityPicker("Wi-Fi 播放", selection: $music.wifiQuality)
                    .accessibilityIdentifier("quality.wifi")
                qualityPicker("蜂窝网络播放", selection: $music.cellularQuality)
                    .accessibilityIdentifier("quality.cellular")
            }
            if let model = playback as? NowPlayingModel {
                @Bindable var model = model
                Section {
                    Toggle("AutoMix 智能衔接", isOn: $model.isAutoMixEnabled)
                        .accessibilityIdentifier("playback.autoMix")
                    if model.isAutoMixEnabled {
                        Picker("对拍门槛", selection: $model.autoMixThreshold) {
                            Text("标准（0.42）").tag(AutoMixThreshold.standard)
                            Text("宽松（0.20）").tag(AutoMixThreshold.relaxed)
                        }
                        .accessibilityIdentifier("playback.autoMixThreshold")
                    }
                } footer: {
                    Text(model.autoMixStatus ?? "适用于本地、已下载和在线歌曲。在线歌曲需要提前补取音频，可能使用蜂窝流量。宽松档会尝试更多组合，节拍不清晰时可能出现错拍。")
                }
                Section {
                    Picker("音效预设", selection: $model.equalizerPreset) {
                        ForEach(AudioEqualizerPreset.allCases, id: \.self) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("playback.equalizer")
                    if model.equalizerPreset.isEnabled {
                        EqualizerBandsView(preset: model.equalizerPreset)
                    }
                } header: {
                    Text("均衡器")
                } footer: {
                    Text("均衡器实时作用于本地、已下载和在线歌曲。低音增强等预设提升较大时可能增加失真。")
                }
            }
            if let downloads { DownloadQualitySection(downloads: downloads) }
            Section {
                LabeledContent("当前音质", value: actualQuality)
                    .accessibilityIdentifier("quality.actual")
            }
        }
        .navigationTitle("音质与音效")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("quality.page")
    }

    private var actualQuality: String {
        Self.actualQuality(for: playback as? NowPlayingModel)
    }

    static func actualQuality(for model: NowPlayingModel?) -> String {
        guard let model, model.hasCurrent else { return "未在播放在线歌曲" }
        if model.displaysDownloadedQuality() {
            if let value = model.actualQuality {
                let title = NeteaseMusicQuality(rawValue: value)?.title ?? value
                return "已下载（\(title)）"
            }
            if let format = model.loadedAudioFileFormat {
                return "已下载（\(format)）"
            }
            return "已下载"
        }
        guard model.current.isOnline, let value = model.actualQuality else { return "未在播放在线歌曲" }
        return NeteaseMusicQuality(rawValue: value)?.title ?? value
    }

    private func qualityPicker(_ title: String, selection: Binding<NeteaseMusicQuality>) -> some View {
        Picker(selection: selection) {
            ForEach(NeteaseMusicQuality.allCases, id: \.self) { quality in
                Text(quality.title).tag(quality)
            }
        } label: { Text(title) }
        .pickerStyle(.navigationLink)
    }
}

struct MusicQualityFeedback: ViewModifier {
    var isVisible = true
    @Environment(\.libraryToastCenter) private var toasts

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if isVisible, let toasts, let presentation = toasts.current, case .error = presentation.toast {
                LibraryToastView(toast: presentation.toast, dismiss: { toasts.dismiss(presentation) }, openRoute: { _ in })
                    .padding(presentation.toast.insets)
            }
        }
    }
}

private struct DownloadQualitySection: View {
    @Bindable var downloads: NeteaseDownloadStore
    var body: some View {
        Section("下载") {
            Picker(selection: $downloads.quality) {
                ForEach(NeteaseMusicQuality.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: { Text("下载音质") }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("quality.download")
            Toggle("允许蜂窝网络下载", isOn: $downloads.allowsCellular)
                .accessibilityIdentifier("quality.download.cellular")
        }
    }
}


private struct EqualizerBandsView: View {
    let preset: AudioEqualizerPreset

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            ForEach(Array(AudioEqualizerPreset.bandFrequencies.enumerated()), id: \.offset) { index, frequency in
                let gain = preset.gains[min(index, preset.gains.count - 1)]
                VStack(spacing: 5) {
                    Text(gainLabel(gain))
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Capsule()
                        .fill(.tint.opacity(0.18))
                        .frame(width: 8, height: 44)
                        .overlay(alignment: gain >= 0 ? .bottom : .top) {
                            Capsule()
                                .fill(gain == 0 ? Color.secondary.opacity(0.35) : Color.accentColor)
                                .frame(width: 8, height: max(3, CGFloat(abs(gain)) / 7 * 22))
                        }
                    Text(frequencyLabel(frequency))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("均衡器曲线：\(preset.title)")
    }

    private func gainLabel(_ gain: Float) -> String {
        let value = Int(gain.rounded())
        return value > 0 ? "+\(value)" : "\(value)"
    }

    private func frequencyLabel(_ frequency: Float) -> String {
        if frequency >= 1000 { return "\(String(format: "%g", frequency / 1000))K" }
        return "\(Int(frequency))"
    }
}
