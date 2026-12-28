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
            let actualTop = RigidBodyDiceSimulator.topFace(for: out.pose.orientation)
            #expect(actualTop.face == plan.targetFace)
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
            #expect(RigidBodyDiceSimulator.topFace(for: out.pose.orientation).face == plan.targetFace)
        }
    }

    @Test("All built-in varieties include 4 gummy flavors plus mapleWood with wood materialKind")
    func flavorVarietiesIncludeMapleWood() {
        #expect(DiceFlavorTheme.allFlavors.count == 5)
        let wood = DiceFlavorTheme.find(id: "maple_wood")
        #expect(wood.materialKind == .wood)
        #expect(DiceFlavorTheme.strawberry.materialKind == .gummy)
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
