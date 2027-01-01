import Foundation
import simd

/// Built-in culinary categories for the "今天吃啥" fortune-stick lottery pool (96 dishes total).
public enum FoodCategory: String, CaseIterable, Sendable, Identifiable, Codable {
    case chinese
    case hotpotBBQ
    case noodlesRice
    case globalCuisine
    case fastLight
    case lateNightDessert

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chinese: return "中餐炒菜"
        case .hotpotBBQ: return "火锅烤肉"
        case .noodlesRice: return "粉面米饭"
        case .globalCuisine: return "日韩西餐"
        case .fastLight: return "快餐轻食"
        case .lateNightDessert: return "夜宵甜品"
        }
    }

    public var symbolName: String {
        switch self {
        case .chinese: return "flame.fill"
        case .hotpotBBQ: return "fork.knife"
        case .noodlesRice: return "takeoutbag.and.cup.and.straw.fill"
        case .globalCuisine: return "globe.asia.australia.fill"
        case .fastLight: return "leaf.fill"
        case .lateNightDessert: return "moon.stars.fill"
        }
    }

    public var items: [String] {
        switch self {
        case .chinese:
            return [
                "川菜馆", "湘菜小炒", "粤式早茶", "东北菜",
                "杭帮菜", "本帮红烧肉", "酸菜鱼", "水煮鱼",
                "毛血旺", "干锅牛蛙", "椰子鸡", "猪肚鸡",
                "广式烧腊", "煲仔饭", "盐焗鸡", "农家小炒肉",
            ]
        case .hotpotBBQ:
            return [
                "重庆老火锅", "潮汕牛肉火锅", "铜锅涮肉", "寿喜烧",
                "番茄牛腩锅", "炭火烤鱼", "东北泥炉烤肉", "韩式烤五花",
                "日式烧肉", "淄博小烧烤", "夜市撸串", "铁板烧",
                "钵钵鸡", "麻辣烫", "麻辣香锅", "关东煮",
            ]
        case .noodlesRice:
            return [
                "兰州牛肉面", "重庆小面", "武汉热干面", "陕西油泼面",
                "过桥米线", "柳州螺蛳粉", "桂林米粉", "江西拌粉",
                "牛肉粿条", "厦门沙茶面", "豚骨拉面", "日式乌冬面",
                "越南牛肉粉", "扬州炒饭", "台式卤肉饭", "黄焖鸡米饭",
            ]
        case .globalCuisine:
            return [
                "寿司刺身", "日式猪排饭", "炭烤鳗鱼饭", "居酒屋串烧",
                "韩式部队锅", "石锅拌饭", "韩式炸鸡", "意式披萨",
                "番茄肉酱意面", "黑椒牛排", "芝士焗饭", "墨西哥塔可",
                "泰式冬阴功", "咖喱鸡排饭", "海南鸡饭", "黄油鸡咖喱",
            ]
        case .fastLight:
            return [
                "现做牛肉汉堡", "脆皮炸鸡桶", "赛百味", "贝果三明治",
                "轻食沙拉碗", "能量波奇饭", "荞麦鸡胸面", "煎饼果子",
                "潼关肉夹馍", "鲜肉小笼包", "脆底生煎包", "锅贴水饺",
                "鲜虾大馄饨", "麦当劳", "肯德基", "便利店便当",
            ]
        case .lateNightDessert:
            return [
                "麻辣小龙虾", "蒜蓉烤生蚝", "紫苏炒田螺", "广式双皮奶",
                "杨枝甘露", "芋圆烧仙草", "抹茶舒芙蕾", "提拉米苏",
                "巴斯克蛋糕", "可颂配拿铁", "现烤葡式蛋挞", "红豆鲷鱼烧",
                "奶茶配鸡蛋仔", "手搓冰粉", "水果捞", "随便点个外卖",
            ]
        }
    }
}

/// Single lottery stick entry with its label and optional category badge.
public struct LotteryStickItem: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String

    public init(title: String, subtitle: String) {
        self.id = "\(subtitle)|\(title)"
        self.title = title
        self.subtitle = subtitle
    }
}

/// Persisted user configuration for the 3D fortune-stick lottery pools (JSON-backed in `@AppStorage`).
public struct DecisionLotteryConfig: Sendable, Equatable, Codable {
    public var enabledFoodCategories: Set<FoodCategory>
    public var disabledFoodItems: Set<String>
    public var extraFoodItems: [String]
    public var disabledFateItems: Set<String>
    public var extraFateItems: [String]
    public var customItems: [String]
    public var noRepeat: Bool

    public static let defaultFateItems: [String] = [
        "大吉 · 立刻冲", "放手去做", "稳住再看看", "听第一直觉",
        "问问好朋友", "明天再决定", "睡一觉再说", "换个思路",
        "顺其自然", "主动出击", "先缓一缓", "值得试一次",
        "果断拒绝", "小步试错", "按原计划走", "给自己放个假",
        "趁现在下手", "相信好运",
    ]

    public static let `default` = DecisionLotteryConfig(
        enabledFoodCategories: Set(FoodCategory.allCases),
        disabledFoodItems: [],
        extraFoodItems: [],
        disabledFateItems: [],
        extraFateItems: [],
        customItems: ["火锅", "烤鱼", "日料", "烧烤", "轻食沙拉", "麻辣烫"],
        noRepeat: false
    )

    public init(
        enabledFoodCategories: Set<FoodCategory>,
        disabledFoodItems: Set<String>,
        extraFoodItems: [String],
        disabledFateItems: Set<String>,
        extraFateItems: [String],
        customItems: [String],
        noRepeat: Bool
    ) {
        self.enabledFoodCategories = enabledFoodCategories
        self.disabledFoodItems = disabledFoodItems
        self.extraFoodItems = extraFoodItems
        self.disabledFateItems = disabledFateItems
        self.extraFateItems = extraFateItems
        self.customItems = customItems
        self.noRepeat = noRepeat
    }

    /// Resolves the active, deduplicated list of candidate sticks for a given preset.
    public func activeSticks(for preset: DecisionFacePreset) -> [LotteryStickItem] {
        var result: [LotteryStickItem] = []
        var seen: Set<String> = []

        func appendIfUnique(_ title: String, subtitle: String) {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            result.append(LotteryStickItem(title: trimmed, subtitle: subtitle))
        }

        switch preset {
        case .food:
            for category in FoodCategory.allCases where enabledFoodCategories.contains(category) {
                for item in category.items where !disabledFoodItems.contains(item) {
                    appendIfUnique(item, subtitle: category.displayName)
                }
            }
            for extra in extraFoodItems {
                appendIfUnique(extra, subtitle: "我的私藏")
            }

        case .fate:
            for item in Self.defaultFateItems where !disabledFateItems.contains(item) {
                appendIfUnique(item, subtitle: "命运裁决")
            }
            for extra in extraFateItems {
                appendIfUnique(extra, subtitle: "自定义签")
            }

        case .custom:
            for item in customItems {
                appendIfUnique(item, subtitle: "自定义")
            }
        }

        return result
    }

    public static func decode(_ raw: String, legacyCustomFaces: String = "") -> DecisionLotteryConfig {
        if !raw.isEmpty, let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(DecisionLotteryConfig.self, from: data) {
            return decoded
        }
        var cfg = DecisionLotteryConfig.default
        if !legacyCustomFaces.isEmpty {
            let migrated = legacyCustomFaces
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !migrated.isEmpty {
                cfg.customItems = migrated
            }
        }
        return cfg
    }

    public func encode() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}

/// Real-time 3D pose state of the fortune-stick shaker and its ejected winning sticks.
public struct LotteryStepOutput: Sendable {
    public enum Phase: String, Sendable, Equatable {
        case idle
        case shaking
        case ejecting
        case settled
    }

    public let phase: Phase
    /// 0...1 progress within the current active phase.
    public let phaseProgress: Float
    /// Elapsed seconds since draw start.
    public let elapsed: Double
    /// Shaker cup world offset in XZ/Y and tilt orientation.
    public let shakerOffset: SIMD3<Float>
    public let shakerOrientation: simd_quatf
    /// Vertical squash factor for gummy shaker wobble.
    public let shakerScaleY: Float
    /// Winning sticks currently ejected or settled.
    public let drawnItems: [LotteryStickItem]
    /// Feedback events fired on this step (audio clacks & Core Haptics ticks).
    public let firedEvents: [FeedbackEvent]
    /// Non-nil on the exact frame the draw finishes settling.
    public let settledItems: [LotteryStickItem]?

    public init(
        phase: Phase,
        phaseProgress: Float,
        elapsed: Double,
        shakerOffset: SIMD3<Float>,
        shakerOrientation: simd_quatf,
        shakerScaleY: Float,
        drawnItems: [LotteryStickItem],
        firedEvents: [FeedbackEvent],
        settledItems: [LotteryStickItem]?
    ) {
        self.phase = phase
        self.phaseProgress = phaseProgress
        self.elapsed = elapsed
        self.shakerOffset = shakerOffset
        self.shakerOrientation = shakerOrientation
        self.shakerScaleY = shakerScaleY
        self.drawnItems = drawnItems
        self.firedEvents = firedEvents
        self.settledItems = settledItems
    }
}

/// Pure-Swift fair fortune-stick drawing session with exact Fisher-Yates without-replacement sampling,
/// optional no-repeat deck memory, and synchronized rattle/ejection timelines for RealityKit, Audio, and Haptics.
public final class DecisionLotterySession {
    public private(set) var preset: DecisionFacePreset
    public private(set) var config: DecisionLotteryConfig
    public private(set) var drawCount: Int
    public private(set) var drawnHistoryIDs: Set<String> = []
    public private(set) var lastDrawnItems: [LotteryStickItem] = []
    public private(set) var isDrawing: Bool = false
    public private(set) var elapsed: Double = 0
    public let mistapGuardSeconds: Double

    private struct ActiveDraw {
        let items: [LotteryStickItem]
        let shakeDuration: Double
        let ejectDuration: Double
        let totalDuration: Double
        let intensity: Float
        let shakePhaseSeed: Float
        let events: [FeedbackEvent]
        var nextEventIndex: Int = 0
    }

    private var activeDraw: ActiveDraw?
    private var defaultRng = SystemRandomNumberGenerator()

    public init(
        preset: DecisionFacePreset = .food,
        config: DecisionLotteryConfig = .default,
        drawCount: Int = 1,
        mistapGuardSeconds: Double = 0.22
    ) {
        self.preset = preset
        self.config = config
        self.drawCount = min(max(drawCount, 1), 3)
        self.mistapGuardSeconds = mistapGuardSeconds
    }

    public var totalActiveCount: Int {
        config.activeSticks(for: preset).count
    }

    public var remainingCount: Int {
        let pool = config.activeSticks(for: preset)
        guard config.noRepeat else { return pool.count }
        let rem = pool.filter { !drawnHistoryIDs.contains($0.id) }.count
        return rem > 0 ? rem : pool.count
    }

    public func update(preset: DecisionFacePreset, config: DecisionLotteryConfig, drawCount: Int) {
        let clampedCount = min(max(drawCount, 1), 3)
        if self.preset != preset {
            drawnHistoryIDs.removeAll(keepingCapacity: true)
        }
        self.preset = preset
        self.config = config
        self.drawCount = clampedCount
        let validIDs = Set(config.activeSticks(for: preset).map(\.id))
        drawnHistoryIDs = drawnHistoryIDs.intersection(validIDs)
    }

    public func resetDrawnHistory() {
        drawnHistoryIDs.removeAll(keepingCapacity: true)
    }

    /// Starts a fair uniform draw of `min(drawCount, pool.count)` distinct sticks.
    @discardableResult
    public func requestDraw(
        intensity: Float = 0.65,
        reduceMotion: Bool = false
    ) -> (started: Bool, events: [FeedbackEvent]) {
        requestDraw(intensity: intensity, reduceMotion: reduceMotion, using: &defaultRng)
    }

    @discardableResult
    public func requestDraw<R: RandomNumberGenerator>(
        intensity: Float = 0.65,
        reduceMotion: Bool = false,
        using rng: inout R
    ) -> (started: Bool, events: [FeedbackEvent]) {
        if activeDraw != nil && elapsed < mistapGuardSeconds {
            return (false, [])
        }

        let fullPool = config.activeSticks(for: preset)
        guard !fullPool.isEmpty else {
            return (false, [])
        }

        let k = min(drawCount, fullPool.count)
        let selected = sampleWithoutReplacement(from: fullPool, count: k, using: &rng)

        let clampedIntensity = min(max(intensity, 0.25), 1.0)
        let shakeDuration: Double = reduceMotion ? 0.12 : Double(0.68 + clampedIntensity * 0.34)
        let ejectDuration: Double = reduceMotion ? 0.28 : 0.50
        let totalDuration = shakeDuration + ejectDuration
        let events = buildFeedbackTimeline(
            shakeDuration: shakeDuration,
            totalDuration: totalDuration,
            intensity: clampedIntensity,
            reduceMotion: reduceMotion,
            stickCount: selected.count,
            using: &rng
        )

        activeDraw = ActiveDraw(
            items: selected,
            shakeDuration: shakeDuration,
            ejectDuration: ejectDuration,
            totalDuration: totalDuration,
            intensity: clampedIntensity,
            shakePhaseSeed: Float.random(in: 0...(2.0 * .pi), using: &rng),
            events: events
        )
        isDrawing = true
        elapsed = 0
        return (true, events)
    }

    public func step(deltaTime rawDt: TimeInterval) -> LotteryStepOutput {
        guard var draw = activeDraw else {
            return LotteryStepOutput(
                phase: lastDrawnItems.isEmpty ? .idle : .settled,
                phaseProgress: 1,
                elapsed: 0,
                shakerOffset: lastDrawnItems.isEmpty ? .zero : SIMD3<Float>(0, 0, -0.026),
                shakerOrientation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
                shakerScaleY: 1,
                drawnItems: lastDrawnItems,
                firedEvents: [],
                settledItems: nil
            )
        }

        elapsed += max(0, rawDt)
        var fired: [FeedbackEvent] = []
        while draw.nextEventIndex < draw.events.count && draw.events[draw.nextEventIndex].time <= elapsed {
            fired.append(draw.events[draw.nextEventIndex])
            draw.nextEventIndex += 1
        }

        if elapsed >= draw.totalDuration {
            while draw.nextEventIndex < draw.events.count {
                fired.append(draw.events[draw.nextEventIndex])
                draw.nextEventIndex += 1
            }
            lastDrawnItems = draw.items
            activeDraw = nil
            isDrawing = false
            return LotteryStepOutput(
                phase: .settled,
                phaseProgress: 1,
                elapsed: draw.totalDuration,
                shakerOffset: SIMD3<Float>(0, 0, -0.026),
                shakerOrientation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
                shakerScaleY: 1,
                drawnItems: draw.items,
                firedEvents: fired,
                settledItems: draw.items
            )
        }

        activeDraw = draw

        if elapsed < draw.shakeDuration {
            let u = Float(elapsed / max(draw.shakeDuration, 1e-4))
            // Smooth ramp-in and punchy climax envelope
            let env = sin(min(1, u * 1.15) * .pi * 0.5) * (1.0 - 0.18 * u * u)
            let amp = (0.16 + 0.14 * draw.intensity) * env
            let freq: Float = 26.0 + 10.0 * draw.intensity
            let t = Float(elapsed)
            let roll = sin(t * freq + draw.shakePhaseSeed) * amp
            let pitch = (0.18 * env) + cos(t * freq * 1.37 + draw.shakePhaseSeed) * (amp * 0.72)
            let yaw = sin(t * freq * 0.65) * (amp * 0.35)
            let hopY = abs(sin(t * freq * 0.95 + draw.shakePhaseSeed)) * (0.011 + 0.008 * draw.intensity) * env
            let swayX = sin(t * freq + draw.shakePhaseSeed) * 0.009 * env
            let swayZ = cos(t * freq * 0.8) * 0.006 * env
            let q = simd_normalize(
                simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
                * simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
                * simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
            )
            let squashY: Float = 1.0 - 0.055 * env * cos(t * freq * 1.9)
            return LotteryStepOutput(
                phase: .shaking,
                phaseProgress: u,
                elapsed: elapsed,
                shakerOffset: SIMD3<Float>(swayX, hopY, swayZ),
                shakerOrientation: q,
                shakerScaleY: squashY,
                drawnItems: draw.items,
                firedEvents: fired,
                settledItems: nil
            )
        } else {
            let u = Float((elapsed - draw.shakeDuration) / max(draw.ejectDuration, 1e-4))
            let smooth = u * u * (3 - 2 * u)
            // Recoil kick as sticks pop out, then glide cleanly back to make room for fanned sticks
            let recoil = sin(min(1, u * 2.2) * .pi) * 0.14 * (1 - u)
            let zBack = -0.026 * smooth
            let q = simd_quatf(angle: -recoil, axis: SIMD3<Float>(1, 0, 0))
            let squashY: Float = 1.0 + sin(min(1, u * 3.0) * .pi) * 0.06 * (1 - u)
            return LotteryStepOutput(
                phase: .ejecting,
                phaseProgress: u,
                elapsed: elapsed,
                shakerOffset: SIMD3<Float>(0, 0, zBack),
                shakerOrientation: q,
                shakerScaleY: squashY,
                drawnItems: draw.items,
                firedEvents: fired,
                settledItems: nil
            )
        }
    }

    // MARK: - Fair Fisher-Yates Sampling Without Replacement

    private func sampleWithoutReplacement<R: RandomNumberGenerator>(
        from fullPool: [LotteryStickItem],
        count k: Int,
        using rng: inout R
    ) -> [LotteryStickItem] {
        var candidates: [LotteryStickItem]
        if config.noRepeat {
            let remaining = fullPool.filter { !drawnHistoryIDs.contains($0.id) }
            if remaining.count >= k {
                candidates = remaining
            } else {
                // Take all remaining unseen sticks first, reset deck, and top up cleanly from the rest
                var picked = remaining
                fisherYatesShuffle(&picked, using: &rng)
                let pickedIDs = Set(picked.map(\.id))
                drawnHistoryIDs.removeAll(keepingCapacity: true)
                var refill = fullPool.filter { !pickedIDs.contains($0.id) }
                let needed = min(k - picked.count, refill.count)
                fisherYatesPartialShuffle(&refill, prefix: needed, using: &rng)
                let combined = picked + refill.prefix(needed)
                for item in combined {
                    drawnHistoryIDs.insert(item.id)
                }
                return combined
            }
        } else {
            candidates = fullPool
        }

        fisherYatesPartialShuffle(&candidates, prefix: k, using: &rng)
        let chosen = Array(candidates.prefix(k))
        if config.noRepeat {
            for item in chosen {
                drawnHistoryIDs.insert(item.id)
            }
        }
        return chosen
    }

    private func fisherYatesPartialShuffle<T, R: RandomNumberGenerator>(
        _ array: inout [T],
        prefix k: Int,
        using rng: inout R
    ) {
        guard array.count > 1, k > 0 else { return }
        let limit = min(k, array.count - 1)
        for i in 0..<limit {
            let j = Int.random(in: i..<array.count, using: &rng)
            if i != j {
                array.swapAt(i, j)
            }
        }
    }

    private func fisherYatesShuffle<T, R: RandomNumberGenerator>(
        _ array: inout [T],
        using rng: inout R
    ) {
        fisherYatesPartialShuffle(&array, prefix: array.count, using: &rng)
    }

    private func buildFeedbackTimeline<R: RandomNumberGenerator>(
        shakeDuration: Double,
        totalDuration: Double,
        intensity: Float,
        reduceMotion: Bool,
        stickCount: Int,
        using rng: inout R
    ) -> [FeedbackEvent] {
        var events: [FeedbackEvent] = []
        var nextID = 0
        var lastTime = -0.01

        func appendMonotonic(_ rawTime: Double, _ kind: FeedbackEvent.Kind, _ power: Float) {
            let t = max(rawTime, lastTime + 0.004)
            lastTime = t
            events.append(FeedbackEvent(id: nextID, time: t, kind: kind, intensity: min(max(power, 0.12), 1.0)))
            nextID += 1
        }

        appendMonotonic(0.0, .launch, 0.62)

        if !reduceMotion {
            // Crisp rhythmic bundle-rattle clacks inside the shaker cup
            var t = 0.065
            var toggle = false
            while t < shakeDuration - 0.04 {
                let jitter = Double.random(in: 0.055...0.095, using: &rng)
                let progress = Float(t / max(shakeDuration, 0.1))
                let power = (0.28 + 0.42 * intensity) * (0.75 + 0.35 * sin(progress * .pi))
                appendMonotonic(t, toggle ? .dieCollision : .rimHit, power)
                toggle.toggle()
                t += jitter
            }
        }

        // Winning stick ejection pop(s)
        for idx in 0..<stickCount {
            let popTime = shakeDuration + Double(idx) * 0.055
            appendMonotonic(popTime, .bounce, 0.72)
        }

        appendMonotonic(totalDuration, .settle, 0.64)
        appendMonotonic(totalDuration + 0.045, .easterEgg6, 0.52)
        return events
    }
}
