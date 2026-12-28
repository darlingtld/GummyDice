import Foundation

/// Presets and custom-face serialization for the 6-sided decision die.
public enum DecisionFacePreset: String, CaseIterable, Sendable, Identifiable {
    case food
    case fate
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .food: return "今天吃啥"
        case .fate: return "命运裁决"
        case .custom: return "自定义"
        }
    }

    public static let foodFaces: [String] = ["火锅", "烤鱼", "日料", "烧烤", "想吃什么就吃什么", "不吃"]
    public static let fateFaces: [String] = ["冲鸭", "稳住", "再想想", "放手去做", "问问朋友", "明天再说"]

    public static func parseCustom(_ stored: String) -> [String] {
        let parts = stored.split(separator: "\n", omittingEmptySubsequences: false).map { String($0.prefix(6)) }
        var result = Array(parts.prefix(6))
        while result.count < 6 {
            result.append("")
        }
        return result
    }

    public static func encodeCustom(_ faces: [String]) -> String {
        var normalized = faces.prefix(6).map { face in
            String(face.replacingOccurrences(of: "\n", with: "").prefix(6))
        }
        while normalized.count < 6 {
            normalized.append("")
        }
        return normalized.joined(separator: "\n")
    }

    public func faces(custom: String) -> [String] {
        switch self {
        case .food: return Self.foodFaces
        case .fate: return Self.fateFaces
        case .custom: return Self.parseCustom(custom)
        }
    }
}
