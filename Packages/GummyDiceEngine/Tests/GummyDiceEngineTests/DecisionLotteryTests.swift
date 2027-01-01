import Foundation
import Testing
@testable import GummyDiceEngine

@Suite("DecisionLotterySession & Food Pool")
struct DecisionLotteryTests {
    @Test("Default food lottery pool exposes 6 categories and 96 unique built-in dishes")
    func defaultFoodPoolCompleteness() {
        let config = DecisionLotteryConfig.default
        let sticks = config.activeSticks(for: .food)
        #expect(FoodCategory.allCases.count == 6)
        #expect(sticks.count == 96)
        #expect(Set(sticks.map(\.title)).count == 96)

        let fateSticks = config.activeSticks(for: .fate)
        #expect(fateSticks.count == 18)
        #expect(Set(fateSticks.map(\.title)).count == 18)
    }

    @Test("Category toggling, individual exclusions, custom additions, and JSON round-trip work cleanly")
    func poolFilteringAndPersistence() {
        var config = DecisionLotteryConfig.default
        config.enabledFoodCategories = [.hotpotBBQ]
        config.disabledFoodItems = ["关东煮"]
        config.extraFoodItems = ["楼下牛肉面", "炭火烤鱼"] // duplicate built-in title should deduplicate

        let sticks = config.activeSticks(for: .food)
        #expect(sticks.count == 16) // 16 - 1 disabled + 1 unique extra
        #expect(!sticks.contains(where: { $0.title == "关东煮" }))
        #expect(sticks.contains(where: { $0.title == "楼下牛肉面" && $0.subtitle == "我的私藏" }))

        let encoded = config.encode()
        let decoded = DecisionLotteryConfig.decode(encoded)
        #expect(decoded == config)

        // Legacy newline custom string migrates cleanly when JSON config is empty
        let migrated = DecisionLotteryConfig.decode("", legacyCustomFaces: "甲\n乙\n丙\n丁\n戊\n己\n庚\n辛")
        #expect(migrated.customItems.count == 8)
    }

    @Test("Multi-draw returns distinct sticks without replacement and no-repeat covers entire pool before refilling")
    func withoutReplacementAndNoRepeatDeck() {
        var rng = SeededGenerator(seed: 20270101)
        var config = DecisionLotteryConfig.default
        config.customItems = (1...10).map { "美食\($0)" }
        config.noRepeat = true

        let session = DecisionLotterySession(preset: .custom, config: config, drawCount: 3)
        var seenFirstCycle: Set<String> = []

        // First 3 draws of 3 sticks = 9 unique sticks; 4th draw takes remaining 1 + 2 refilled without in-draw duplicates
        for drawIdx in 0..<4 {
            let res = session.requestDraw(intensity: 0.7, reduceMotion: true, using: &rng)
            #expect(res.started)
            let out = session.step(deltaTime: 2.0)
            let items = out.settledItems ?? []
            #expect(items.count == 3)
            #expect(Set(items.map(\.id)).count == 3, "No duplicate sticks allowed within one draw")
            if drawIdx < 3 {
                for item in items {
                    #expect(seenFirstCycle.insert(item.id).inserted, "noRepeat must not repeat before deck exhaustion")
                }
            } else {
                // The 1 remaining unseen item must appear in the 4th draw before refill
                let unseenHit = items.filter { !seenFirstCycle.contains($0.id) }
                #expect(unseenHit.count == 1)
            }
        }
    }

    @Test("Lottery Fisher-Yates sampling is statistically uniform across all items")
    func lotteryUniformityChiSquare() {
        var rng = SeededGenerator(seed: 888999)
        var config = DecisionLotteryConfig.default
        config.customItems = (1...12).map { "菜品\($0)" }
        config.noRepeat = false

        let session = DecisionLotterySession(preset: .custom, config: config, drawCount: 1, mistapGuardSeconds: 0)
        var counts = Array(repeating: 0, count: 12)
        let n = 6000
        for _ in 0..<n {
            _ = session.requestDraw(intensity: 0.5, reduceMotion: true, using: &rng)
            let out = session.step(deltaTime: 2.0)
            let title = out.settledItems![0].title
            let idx = Int(title.dropFirst(2))! - 1
            counts[idx] += 1
        }
        let expected = Double(n) / 12.0
        let chi2 = counts.reduce(0.0) { $0 + pow(Double($1) - expected, 2) / expected }
        // df = 11, p = 0.001 critical value = 31.26
        #expect(chi2 < 31.26, "Lottery draw distribution non-uniform: chi2=\(chi2), counts=\(counts)")
    }
}
