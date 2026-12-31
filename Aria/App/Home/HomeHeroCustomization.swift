import FrontAMCore
import FrontAMPages
import SwiftUI

enum HomeHeroCustomization {
    static let orderKey = "home.heroCardOrder.v1"
    static let hiddenKey = "home.heroCardHidden.v1"

    static func decode(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return ids
    }

    static func encode(_ ids: [String]) -> String {
        guard let data = try? JSONEncoder().encode(ids),
              let raw = String(data: data, encoding: .utf8) else { return "" }
        return raw
    }

    static func ordered(_ items: [HomeHeroDeckItem], orderRaw: String) -> [HomeHeroDeckItem] {
        let order = decode(orderRaw)
        guard !order.isEmpty else { return items }
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element.id] ?? Int.max
            let r = rank[rhs.element.id] ?? Int.max
            if l != r { return l < r }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func apply(to items: [HomeHeroDeckItem], orderRaw: String, hiddenRaw: String) -> [HomeHeroDeckItem] {
        let hidden = Set(decode(hiddenRaw))
        return ordered(items.filter { !hidden.contains($0.id) }, orderRaw: orderRaw)
    }
}

extension HomeHeroDeckItem {
    var customizationTitle: String {
        switch self {
        case .quickAction(let item): item.action.title
        case .coverCard(let card): card.title
        case .similarArtists(let card): card.title
        case .similarSongs(let card): card.title
        case .radarPlaylist(let card): card.title
        case .placeholder(let card): card.title
        }
    }

    var customizationSubtitle: String {
        switch self {
        case .quickAction(let item): item.action.eyebrow
        case .coverCard(let card): card.eyebrow
        case .similarArtists(let card): card.eyebrow
        case .similarSongs(let card): card.eyebrow
        case .radarPlaylist: "雷达歌单"
        case .placeholder(let card): card.eyebrow
        }
    }

    var customizationSymbol: String {
        switch self {
        case .quickAction(let item):
            switch item.action {
            case .dailySongs: "sun.max.fill"
            case .styleDailySongs: "wand.and.stars"
            case .hotSongs: "flame.fill"
            case .heartMode: "heart.fill"
            case .privateRadar: "dot.radiowaves.left.and.right"
            case .privateRoaming: "safari.fill"
            case .similarSongs: "music.note.list"
            }
        case .coverCard: "square.stack.fill"
        case .similarArtists: "music.microphone"
        case .similarSongs: "music.note"
        case .radarPlaylist: "dot.radiowaves.left.and.right"
        case .placeholder: "rectangle.dashed"
        }
    }

    var customizationTint: Color {
        switch self {
        case .quickAction(let item):
            switch item.action {
            case .dailySongs: .pink
            case .styleDailySongs: .purple
            case .hotSongs: .orange
            case .heartMode: .red
            case .privateRadar: .orange
            case .privateRoaming: .blue
            case .similarSongs: .indigo
            }
        case .coverCard: .teal
        case .similarArtists: .purple
        case .similarSongs: .indigo
        case .radarPlaylist: .orange
        case .placeholder: .gray
        }
    }
}

struct HomeCardsSettingsPage: View {
    private let deck = AppRuntime.shared.home.heroDeckModel
    private let model = AppRuntime.shared.home.model
    @AppStorage(HomeHeroCustomization.orderKey) private var storedOrderRaw = ""
    @AppStorage(HomeHeroCustomization.hiddenKey) private var storedHiddenRaw = ""

    private var baseItems: [HomeHeroDeckItem] {
        if !deck.items.isEmpty { return deck.items }
        return model.quickActions.map(HomeHeroDeckItem.quickAction)
    }

    var body: some View {
        let all = HomeHeroCustomization.ordered(baseItems, orderRaw: storedOrderRaw)
        let hidden = Set(HomeHeroCustomization.decode(storedHiddenRaw))
        let shown = all.filter { !hidden.contains($0.id) }
        let hiddenItems = all.filter { hidden.contains($0.id) }
        Form {
            if all.isEmpty {
                Section {
                    ContentUnavailableView("暂无可自定义的卡片", systemImage: "rectangle.stack",
                                           description: Text("先打开主页加载推荐卡片，再回来调整顺序或隐藏卡片。"))
                }
            } else {
                Section {
                    ForEach(shown) { item in
                        row(item, isHidden: false)
                    }
                    .onMove(perform: moveShown)
                } header: {
                    Text("显示的卡片")
                } footer: {
                    Text("拖动右侧排序按钮调整顺序；点减号隐藏卡片。只有第一张卡片会显示 Aria 字样。")
                }

                if !hiddenItems.isEmpty {
                    Section("已隐藏的卡片") {
                        ForEach(hiddenItems) { item in
                            row(item, isHidden: true)
                        }
                    }
                }

                Section {
                    Button("恢复默认") {
                        storedOrderRaw = ""
                        storedHiddenRaw = ""
                    }
                    .disabled(storedOrderRaw.isEmpty && storedHiddenRaw.isEmpty)
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("主页卡片")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("account.home-cards")
    }

    private func row(_ item: HomeHeroDeckItem, isHidden: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.customizationSymbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(item.customizationTint.gradient, in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.customizationTitle)
                    .lineLimit(1)
                if !item.customizationSubtitle.isEmpty {
                    Text(item.customizationSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isHidden ? .secondary : .primary)
            Spacer(minLength: 8)
            Button {
                setHidden(item.id, !isHidden)
            } label: {
                Image(systemName: isHidden ? "plus.circle.fill" : "minus.circle.fill")
                    .foregroundStyle(isHidden ? Color.green : Color.red)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(isHidden ? "显示" : "隐藏")\(item.customizationTitle)")
        }
        .accessibilityIdentifier("home-cards.\(item.id)")
    }

    private func moveShown(from source: IndexSet, to destination: Int) {
        let all = HomeHeroCustomization.ordered(baseItems, orderRaw: storedOrderRaw)
        let hidden = Set(HomeHeroCustomization.decode(storedHiddenRaw))
        var shown = all.filter { !hidden.contains($0.id) }
        let hiddenItems = all.filter { hidden.contains($0.id) }
        shown.move(fromOffsets: source, toOffset: destination)
        LibraryHaptics.lightImpact()
        storedOrderRaw = HomeHeroCustomization.encode((shown + hiddenItems).map(\.id))
    }

    private func setHidden(_ id: String, _ hide: Bool) {
        let all = HomeHeroCustomization.ordered(baseItems, orderRaw: storedOrderRaw)
        var hidden = Set(HomeHeroCustomization.decode(storedHiddenRaw))
        if hide { hidden.insert(id) } else { hidden.remove(id) }
        if storedOrderRaw.isEmpty {
            storedOrderRaw = HomeHeroCustomization.encode(all.map(\.id))
        }
        storedHiddenRaw = HomeHeroCustomization.encode(all.filter { hidden.contains($0.id) }.map(\.id))
    }
}
