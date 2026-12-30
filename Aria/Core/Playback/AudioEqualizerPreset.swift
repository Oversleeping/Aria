import Foundation

enum AudioEqualizerPreset: String, CaseIterable, Codable, Sendable, Hashable {
    case off
    case bassBoost
    case vocal
    case pop
    case rock
    case jazz
    case electronic
    case classical
    case treble

    static let bandFrequencies: [Float] = [60, 230, 910, 3600, 14000]

    var title: String {
        switch self {
        case .off: "关闭"
        case .bassBoost: "低音增强"
        case .vocal: "人声"
        case .pop: "流行"
        case .rock: "摇滚"
        case .jazz: "爵士"
        case .electronic: "电子"
        case .classical: "古典"
        case .treble: "高音增强"
        }
    }

    var isEnabled: Bool { self != .off }

    var gains: [Float] {
        switch self {
        case .off: [0, 0, 0, 0, 0]
        case .bassBoost: [6, 4, 1, 0, 0]
        case .vocal: [-2, 0, 3, 4, 1]
        case .pop: [2, 4, 2, 1, 2]
        case .rock: [5, 2, -1, 3, 4]
        case .jazz: [3, 1, 1, 2, 3]
        case .electronic: [5, 3, -1, 2, 5]
        case .classical: [3, 2, 0, 2, 3]
        case .treble: [0, 0, 1, 3, 6]
        }
    }
}
