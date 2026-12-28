import Foundation
import simd
import Testing
@testable import GummyDiceEngine

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@Suite("RollTrajectoryEngine & RoundedCubeMath")
struct RollTrajectoryEngineTests {
    @Test("Analytical support height equals half edge when resting flat on every face 1..6")
    func flatRestingSupportHeight() {
        let edge: Float = 0.06
        let radius: Float = 0.015
        for face in 1...6 {
            let q = RoundedCubeMath.targetFaceUpQuaternion(face: face)
            let h = RoundedCubeMath.supportHeight(orientation: q, edgeLength: edge, cornerRadius: radius)
            #expect(abs(h - edge * 0.5) < 1e-5)
        }
    }

    @Test("Analytical support height peaks at body diagonal and stays bounded across random orientations")
    func randomOrientationBounds() {
        let edge: Float = 0.06
        let radius: Float = 0.015
        let maxPossible = (edge * 0.5 - radius) * sqrt(3.0) + radius
        var rng = SeededGenerator(seed: 42)
        for _ in 0..<200 {
            let axis = simd_normalize(SIMD3<Float>(
                Float.random(in: -1...1, using: &rng),
                Float.random(in: -1...1, using: &rng),
                Float.random(in: -1...1, using: &rng)
            ))
            let angle = Float.random(in: 0..<(2 * .pi), using: &rng)
            let h = RoundedCubeMath.supportHeight(
                orientation: simd_quatf(angle: angle, axis: axis),
                edgeLength: edge,
                cornerRadius: radius
            )
            #expect(h >= edge * 0.5 - 1e-5)
            #expect(h <= maxPossible + 1e-5)
        }
    }

    @Test("Anti-fatigue prevents back-to-back suspense rolls and lands accurately on every fair target face")
    func antiFatigueAndRealPhysicsAccuracy() {
        let engine = RollTrajectoryEngine()
        var rng = SeededGenerator(seed: 2026)
        var lastWasSuspense = false
        var suspenseCount = 0

        for _ in 0..<60 {
            let result = engine.requestRoll(using: &rng)
            guard case .started(let plan, _) = result else {
                Issue.record("Expected roll to start from idle")
                return
            }
            if plan.tier == .suspenseTease {
                #expect(!lastWasSuspense, "Suspense tier must never trigger twice in a row")
                suspenseCount += 1
            }
            lastWasSuspense = (plan.tier == .suspenseTease)

            // Verify every keyframe stays inside tight central sway zone and reasonable overhead jump height
            for kf in plan.keyframes {
                let sway = hypot(kf.position.x, kf.position.z)
                #expect(sway <= engine.edgeLength * 0.40, "Horizontal sway must stay compact near center")
                #expect(kf.position.y <= engine.edgeLength * 2.25, "Vertical jump must stay well below overhead camera")
            }

            let out = engine.step(deltaTime: plan.duration + 0.1)
            #expect(out.settledOutcome?.face == plan.targetFace)
            let actualTop = engine.geometry.restingValue(orientation: out.pose.orientation)
            #expect(actualTop.value == plan.targetFace)
            #expect(actualTop.alignment > 0.999)
        }
        #expect(suspenseCount >= 3 && suspenseCount <= 25)
    }

    @Test("Consecutive rolls exhibit genuine physical variety in duration, bounce count, and resting yaw")
    func rollToRollPhysicalVariety() {
        let engine = RollTrajectoryEngine()
        var rng = SeededGenerator(seed: 888)
        var durations: [Double] = []
        var revolutions: [Double] = []
        var bounceCounts: Set<Int> = []

        for _ in 0..<30 {
            guard case .started(let plan, _) = engine.requestRoll(using: &rng) else {
                Issue.record("Roll failed to start")
                return
            }
            durations.append(plan.duration)
            bounceCounts.insert(plan.events.filter { $0.kind == .bounce }.count)

            // Sum exact 3D angular rotation across all keyframes (in full 360° revolutions)
            var totalRad: Double = 0
            for i in 1..<plan.keyframes.count {
                let dq = plan.keyframes[i].orientation * plan.keyframes[i - 1].orientation.inverse
                let wClamped = min(max(Double(abs(dq.real)), 0.0), 1.0)
                totalRad += 2.0 * acos(wClamped)
            }
            revolutions.append(totalRad / (2.0 * .pi))

            _ = engine.step(deltaTime: plan.duration + 0.05)
        }

        let minDur = durations.min() ?? 0
        let maxDur = durations.max() ?? 0
        let minRev = revolutions.min() ?? 0
        let maxRev = revolutions.max() ?? 0
        let avgRev = revolutions.reduce(0, +) / Double(max(1, revolutions.count))
        print(String(format: "30 rolls -> dur: %.2fs...%.2fs | revolutions: %.1f...%.1f (avg %.1f turns) | bounces: %@", minDur, maxDur, minRev, maxRev, avgRev, "\(bounceCounts.sorted())"))
        #expect(minRev >= 2.0, "Even the shortest roll must visibly tumble at least 2 full 360° revolutions (8+ faces)")
        #expect(avgRev >= 4.0, "Average roll should tumble vigorously through 4+ full revolutions")
        #expect(maxDur - minDur >= 0.85, "Roll durations should vary noticeably across throws")
        #expect(bounceCounts.count >= 3, "Bounce counts should vary across physical throw styles")
    }

    @Test("0.25s mistap guard blocks early taps and mid-air interrupt preserves StreakCount invariant")
    func mistapGuardAndMidAirInterrupt() {
        let engine = RollTrajectoryEngine()
        var rng = SeededGenerator(seed: 7)

        // First settled 6
        guard case .started(let p1, _) = engine.requestRoll(using: &rng, forcedTier: .quickPop, forcedFace: 6) else {
            Issue.record("p1 failed")
            return
        }
        let s1 = engine.step(deltaTime: p1.duration + 0.05)
        #expect(s1.settledOutcome?.face == 6)
        #expect(s1.settledOutcome?.streakCount == 1)

        // Start a roll toward face 2, then tap at 0.10s -> MUST be ignored
        _ = engine.requestRoll(using: &rng, forcedTier: .standardBounce, forcedFace: 2)
        _ = engine.step(deltaTime: 0.10)
        if case .ignoredMistapGuard = engine.requestRoll(using: &rng) {
            // Expected
        } else {
            Issue.record("Tap inside 0.25s guard should be ignored")
        }

        // Advance to 0.45s (past 0.25s) and interrupt with a new roll toward face 6
        _ = engine.step(deltaTime: 0.35)
        guard case .started(let p3, let interrupted) = engine.requestRoll(using: &rng, forcedTier: .quickPop, forcedFace: 6) else {
            Issue.record("Mid-air interrupt should succeed")
            return
        }
        #expect(interrupted == true)
        // Interrupted roll never settled -> streakCount is still 1 before p3 settles
        #expect(engine.streakCount == 1)

        let s3 = engine.step(deltaTime: p3.duration + 0.05)
        #expect(s3.settledOutcome?.face == 6)
        #expect(s3.settledOutcome?.streakCount == 2)
    }

    @Test("FeedbackEvent timeline is strictly monotonically increasing and zero-clipping holds every frame")
    func monotonicTimelineAndZeroClipping() {
        let engine = RollTrajectoryEngine()
        var rng = SeededGenerator(seed: 99)

        for tail in [SuspenseTailKind.edgeTeeter, .lastSecondFlip] {
            for face in [1, 4, 6] {
                guard case .started(let plan, _) = engine.requestRoll(
                    using: &rng,
                    forcedTier: .suspenseTease,
                    forcedTail: tail,
                    forcedFace: face
                ) else {
                    Issue.record("Failed to start suspense roll")
                    return
                }

                // Strictly increasing timestamps
                for i in 1..<plan.events.count {
                    #expect(plan.events[i].time > plan.events[i - 1].time)
                }

                // Step at 60Hz and confirm lowestPointY >= 0 on every frame
                let dt = 1.0 / 60.0
                var settled: SettledOutcome?
                while settled == nil {
                    let out = engine.step(deltaTime: dt)
                    #expect(out.pose.lowestPointY >= -1e-5)
                    settled = out.settledOutcome
                }
                #expect(settled?.face == face)
            }
        }
    }

    @Test("Multi-dice layouts keep every pair of homes beyond the no-contact clearance and inside the dish")
    func multiDiceLayoutClearance() {
        for count in MultiDiceLayout.supportedCounts {
            let layout = MultiDiceLayout.layout(count: count)
            #expect(layout.homeOffsets.count == count)
            let clearance = MultiDiceLayout.clearanceDistance(edgeLength: layout.edgeLength, swayFraction: layout.maxSwayFraction)
            for i in 0..<count {
                for j in (i + 1)..<count {
                    #expect(simd_distance(layout.homeOffsets[i], layout.homeOffsets[j]) >= clearance)
                }
                let outerReach = simd_length(layout.homeOffsets[i])
                    + MultiDiceLayout.boundingRadius(edgeLength: layout.edgeLength)
                    + layout.maxSwayFraction * layout.edgeLength
                #expect(outerReach <= 0.0888, "Dice must stay strictly inside the frosted dish")
            }
        }
    }

    @Test("Scaled multi-dice engines never sway past the layout bound and land on their fair target faces")
    func scaledEngineSwayStaysWithinLayoutBound() {
        let layout = MultiDiceLayout.layout(count: 3)
        var rng = SeededGenerator(seed: 31337)
        let engine = RollTrajectoryEngine(
            edgeLength: layout.edgeLength,
            cornerRadius: layout.cornerRadius,
            maxSwayFraction: layout.maxSwayFraction
        )
        let bound = layout.maxSwayFraction * layout.edgeLength + 1e-5

        for _ in 0..<25 {
            guard case .started(let plan, _) = engine.requestRoll(using: &rng) else {
                Issue.record("Roll failed to start")
                return
            }
            for kf in plan.keyframes {
                #expect(hypot(kf.position.x, kf.position.z) <= bound)
            }
            let out = engine.step(deltaTime: plan.duration + 0.05)
            #expect(engine.geometry.restingValue(orientation: out.pose.orientation).value == plan.targetFace)
        }
    }

    @Test("All built-in varieties include 4 gummy flavors plus wood, porcelain, crystal ice, and brass")
    func flavorVarietiesIncludeNewMaterials() {
        #expect(DiceFlavorTheme.allFlavors.count == 8)
        #expect(DiceFlavorTheme.strawberry.materialKind == .gummy)
        #expect(DiceFlavorTheme.find(id: "maple_wood").materialKind == .wood)
        #expect(DiceFlavorTheme.find(id: "porcelain").materialKind == .porcelain)
        #expect(DiceFlavorTheme.find(id: "crystal_ice").materialKind == .glass)
        #expect(DiceFlavorTheme.find(id: "brass").materialKind == .metal)
    }

    @Test("Every DieKind satisfies value, opposite-sum, resting orientation, and bounding radius invariants")
    func dieGeometryInvariants() {
        let maxCubeRadius = MultiDiceLayout.boundingRadius(edgeLength: 0.06)
        let expectedOppositeSums: [DieKind: Int] = [
            .pips: 7,
            .decision: 7,
            .coin: 3,
            .d8: 9,
            .d12: 13,
            .d20: 21,
        ]

        for kind in DieKind.allCases {
            let geo = DieGeometry.make(kind: kind, edgeLength: 0.06, cornerRadius: 0.015)
            #expect(geo.faces.count == kind.faceCount)
            #expect(Set(geo.faces.map(\.value)) == Set(1...kind.faceCount))
            #expect(geo.boundingRadius <= maxCubeRadius + 1e-6)

            for v in 1...kind.faceCount {
                let q = geo.restingOrientation(value: v)
                let resting = geo.restingValue(orientation: q)
                #expect(resting.value == v)
                #expect(resting.alignment > 0.999)
            }

            if let targetSum = expectedOppositeSums[kind] {
                for face in geo.faces {
                    let opp = geo.faces.min { simd_dot(face.normal, $0.normal) < simd_dot(face.normal, $1.normal) }!
                    #expect(simd_dot(face.normal, opp.normal) < -0.999)
                    #expect(face.value + opp.value == targetSum)
                }
            }
        }
    }

    @Test("symmetryRemap relabels every ordered pair of faces on every DieKind")
    func symmetryRemapAllKinds() {
        for kind in DieKind.allCases {
            let geo = DieGeometry.make(kind: kind, edgeLength: 0.06, cornerRadius: 0.015)
            for a in 1...kind.faceCount {
                for b in 1...kind.faceCount {
                    let remap = geo.symmetryRemap(from: a, to: b)
                    let oriented = geo.restingOrientation(value: b) * remap
                    let result = geo.restingValue(orientation: oriented)
                    #expect(result.value == a)
                    #expect(result.alignment > 0.999)
                }
            }
        }
    }

    @Test("Coin, D4, D8, D12, and D20 settle accurately on target faces without tabletop clipping")
    func polyhedralAndCoinRolls() {
        var rng = SeededGenerator(seed: 20261228)
        for kind in [DieKind.coin, .d4, .d8, .d12, .d20] {
            let engine = RollTrajectoryEngine(kind: kind)
            for rollIdx in 0..<12 {
                guard case .started(let plan, _) = engine.requestRoll(using: &rng) else {
                    Issue.record("Roll failed for \(kind)")
                    return
                }
                if rollIdx < 3 {
                    let dt = 1.0 / 60.0
                    var settled: SettledOutcome?
                    while settled == nil {
                        let out = engine.step(deltaTime: dt)
                        #expect(out.pose.lowestPointY >= -1e-5)
                        settled = out.settledOutcome
                    }
                    #expect(settled?.face == plan.targetFace)
                } else {
                    let out = engine.step(deltaTime: plan.duration + 0.1)
                    #expect(out.settledOutcome?.face == plan.targetFace)
                }
                let actual = engine.geometry.restingValue(orientation: engine.currentPose.orientation)
                #expect(actual.value == plan.targetFace)
                #expect(actual.alignment > 0.996)
            }
        }
    }

    @Test("OutcomeMoodTier adapts to max/min faces for polyhedra and stays neutral for coin/decision")
    func outcomeMoodRules() {
        #expect(OutcomeMoodTier.forValue(20, kind: .d20) == .luckySix)
        #expect(OutcomeMoodTier.forValue(1, kind: .d20) == .poutyOne)
        #expect(OutcomeMoodTier.forValue(12, kind: .d20) == .playfulMid)
        #expect(OutcomeMoodTier.forValue(4, kind: .d4) == .luckySix)
        #expect(OutcomeMoodTier.forValue(1, kind: .coin) == .playfulMid)
        #expect(OutcomeMoodTier.forValue(2, kind: .coin) == .playfulMid)
        #expect(OutcomeMoodTier.forValue(1, kind: .decision) == .playfulMid)
        #expect(OutcomeMoodTier.forValue(6, kind: .decision) == .playfulMid)
    }

    @Test("DecisionFacePreset pads missing lines and truncates faces longer than 6 characters")
    func decisionFacePresetParsing() {
        #expect(DecisionFacePreset.parseCustom("a\nb") == ["a", "b", "", "", "", ""])
        let truncated = DecisionFacePreset.parseCustom("123456789\n火锅")
        #expect(truncated[0] == "123456")
        #expect(truncated[1] == "火锅")
        #expect(truncated.count == 6)
    }

    @Test("Reduce Motion produces 0.45s accessible roll without suspense tail")
    func reduceMotionFallback() {
        let engine = RollTrajectoryEngine()
        var rng = SeededGenerator(seed: 123)
        guard case .started(let plan, _) = engine.requestRoll(using: &rng, reduceMotion: true, forcedFace: 3) else {
            Issue.record("Reduce motion roll failed")
            return
        }
        #expect(plan.tier == .reducedMotion)
        #expect(plan.duration == 0.45)
        #expect(plan.suspenseTail == .none)
        let out = engine.step(deltaTime: 0.50, reduceMotion: true)
        #expect(out.settledOutcome?.face == 3)
    }
}
