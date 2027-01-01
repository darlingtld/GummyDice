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

    @Test("Multi-dice layouts keep initial home positions non-overlapping and comfortably inside the bowl rim")
    func multiDiceLayoutClearance() {
        let bowl = BowlGeometry.standard
        for count in MultiDiceLayout.supportedCounts {
            let layout = MultiDiceLayout.layout(count: count)
            #expect(layout.homeOffsets.count == count)
            let bound = MultiDiceLayout.boundingRadius(edgeLength: layout.edgeLength)
            for i in 0..<count {
                for j in (i + 1)..<count {
                    #expect(simd_distance(layout.homeOffsets[i], layout.homeOffsets[j]) >= 2.0 * bound)
                }
                let outerReach = simd_length(layout.homeOffsets[i]) + bound
                #expect(outerReach <= bowl.innerRimRadius, "Dice must start strictly inside the bowl inner rim")
            }
        }
    }

    @Test("Shared-bowl MultiBodyDiceSimulator triggers real die-to-die collisions, rim rebounds, and flat settling")
    func multiBodyCollisionsAndRimRebound() {
        var rng = SeededGenerator(seed: 777123)
        let session = MultiDicePhysicsSession(count: 3, kind: .pips)

        let p0 = session.currentPoses[0].positionXZ
        let p1 = session.currentPoses[1].positionXZ
        let dir = simd_normalize(p1 - p0)
        guard case .started(let dur, let events) = session.requestRoll(
            input: .flick(velocityXZ: dir * 1.15, targetIndex: 0),
            material: .porcelain,
            using: &rng
        ) else {
            Issue.record("Flick failed to start")
            return
        }
        #expect(dur > 0.3 && dur <= 4.6)
        #expect(events.contains(where: { $0.kind == .dieCollision }))

        var settled: [SettledOutcome]?
        while settled == nil {
            let out = session.step(deltaTime: 1.0 / 60.0)
            for pose in out.poses {
                #expect(pose.lowestPointY >= -1e-5)
                #expect(simd_length(pose.positionXZ) <= session.bowl.innerRimRadius + 1e-4)
            }
            settled = out.settledOutcomes
        }
        #expect(settled?.count == 3)
        for pose in session.currentPoses {
            #expect(session.geometry.restingValue(orientation: pose.orientation).alignment > 0.996)
        }
    }

    @Test("Position continuity holds across consecutive rolls and hard flicks strike the bowl rim with azimuth")
    func positionContinuityAndRimHit() {
        var rng = SeededGenerator(seed: 998877)
        let session = MultiDicePhysicsSession(count: 1, kind: .d20)

        guard case .started(let dur, let events) = session.requestRoll(
            input: .flick(velocityXZ: SIMD2<Float>(1.60, 0.05), targetIndex: nil),
            material: .glass,
            using: &rng
        ) else {
            Issue.record("Rim flick failed")
            return
        }
        let rimEvents = events.filter { $0.kind == .rimHit }
        #expect(!rimEvents.isEmpty)
        #expect(rimEvents.allSatisfy { $0.azimuth != nil })

        let out1 = session.step(deltaTime: dur + 0.1)
        #expect(out1.settledOutcomes?.count == 1)
        let restXZAfterRoll1 = session.currentPoses[0].positionXZ

        guard case .started = session.requestRoll(input: .tapOrShake, material: .glass, using: &rng) else {
            Issue.record("Second roll failed")
            return
        }
        let firstStep = session.step(deltaTime: 0.0)
        #expect(simd_distance(firstStep.poses[0].positionXZ, restXZAfterRoll1) < 1e-4)
    }

    @Test("Gummy exhibits underdamped spring wobble while metal stays strictly rigid, and anti-stacking slides upper die flat")
    func materialWobbleAndAntiStacking() {
        var rng = SeededGenerator(seed: 314159)

        let gummySession = MultiDicePhysicsSession(count: 1, kind: .pips)
        _ = gummySession.requestRoll(input: .chargeRelease(power: 0.8, targetIndex: nil), material: .gummy, using: &rng)
        var sawGummySquash = false
        var sawGummyOvershoot = false
        while gummySession.isRolling {
            let out = gummySession.step(deltaTime: 1.0 / 120.0)
            let sy = out.poses[0].scale.y
            if sy < 0.94 { sawGummySquash = true }
            if sy > 1.02 { sawGummyOvershoot = true }
        }
        #expect(sawGummySquash)
        #expect(sawGummyOvershoot)

        let metalSession = MultiDicePhysicsSession(count: 1, kind: .pips)
        _ = metalSession.requestRoll(input: .chargeRelease(power: 0.8, targetIndex: nil), material: .metal, using: &rng)
        while metalSession.isRolling {
            let out = metalSession.step(deltaTime: 1.0 / 60.0)
            #expect(out.poses[0].scale == SIMD3<Float>(repeating: 1))
        }

        // Anti-stacking: place die 1 directly above die 0 and ensure both settle flat side-by-side
        let geo = DieGeometry.make(kind: .pips, edgeLength: 0.048, cornerRadius: 0.012)
        let stacked = MultiBodyDiceSimulator.simulate(
            initialStates: [
                BodyInitialState(position: SIMD3<Float>(0, 0.024, 0), orientation: geo.restingOrientation(value: 1), linearVelocity: .zero, angularVelocity: .zero),
                BodyInitialState(position: SIMD3<Float>(0.002, 0.075, 0.001), orientation: geo.restingOrientation(value: 6), linearVelocity: SIMD3<Float>(0, -0.1, 0), angularVelocity: .zero),
            ],
            geometry: geo,
            material: .wood
        )
        let finalDist = hypot(
            stacked.finalPositions[0].x - stacked.finalPositions[1].x,
            stacked.finalPositions[0].z - stacked.finalPositions[1].z
        )
        #expect(finalDist > 0.042)
        for q in stacked.finalOrientations {
            #expect(geo.restingValue(orientation: q).alignment > 0.996)
        }
    }

    @Test("All 7 die kinds and 5 materials settle crisply without timeouts, center drift, or outward drift")
    func zeroSettlingDriftAndNaturalPacing() {
        var rng = SeededGenerator(seed: 424242)
        for kind in DieKind.allCases {
            for material in DiceMaterialKind.allCases {
                let session = MultiDicePhysicsSession(count: 1, kind: kind)
                guard case .started(let dur, _) = session.requestRoll(input: .tapOrShake, material: material, using: &rng) else {
                    Issue.record("Roll failed for \(kind)/\(material)")
                    return
                }
                #expect(dur < 3.6, "\(kind)/\(material) took \(dur)s (should settle naturally, never hang)")

                var history: [(SIMD2<Float>, Float)] = []
                while session.isRolling {
                    let out = session.step(deltaTime: 1.0 / 60.0)
                    let p = out.poses[0]
                    history.append((p.positionXZ, session.geometry.restingValue(orientation: p.orientation).alignment))
                }
                #expect(history.last!.1 > 0.999)

                // Once flat (alignment > 0.992), residual horizontal slide must be crisp and short (no creeping!)
                if let firstFlat = history.lastIndex(where: { $0.1 < 0.992 }) {
                    let flatStart = min(firstFlat + 1, history.count - 1)
                    let slideAfterFlat = simd_distance(history[flatStart].0, history.last!.0)
                    #expect(slideAfterFlat < 0.025, "\(kind)/\(material) slid \(slideAfterFlat)m after landing flat")
                }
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

    @Test("All built-in varieties include 2 distinct gummy flavors plus wood, porcelain, crystal ice, and brass")
    func flavorVarietiesIncludeNewMaterials() {
        #expect(DiceFlavorTheme.allFlavors.count == 6)
        #expect(DiceFlavorTheme.allFlavors.filter { $0.materialKind == .gummy }.count == 2)
        #expect(DiceFlavorTheme.strawberry.materialKind == .gummy)
        #expect(DiceFlavorTheme.muscat.materialKind == .gummy)
        #expect(DiceFlavorTheme.find(id: "peach") == .strawberry)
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

    private func pearsonChiSquare(_ counts: [Int]) -> Double {
        let total = Double(counts.reduce(0, +))
        let expected = total / Double(counts.count)
        return counts.reduce(0.0) { acc, c in
            let diff = Double(c) - expected
            return acc + (diff * diff) / expected
        }
    }

    private func serialRepeatZScore(sameCount: Int, total: Int, faceCount: Int) -> Double {
        let p = 1.0 / Double(faceCount)
        let n = Double(total)
        let sd = sqrt(n * p * (1.0 - p))
        return (Double(sameCount) - n * p) / sd
    }

    @Test("Coin PGS solver and launch kinematics have zero Face-1 structural bias and zero start-face stickiness")
    func coinSymmetryAcrossMaterialsAndStartFaces() {
        var totalFace1 = 0
        var totalSame = 0
        var totalRolls = 0

        for (matIdx, material) in [DiceMaterialKind.gummy, .metal].enumerated() {
            var rng = SeededGenerator(seed: UInt64(90210 + matIdx * 7919))
            let session = MultiDicePhysicsSession(count: 1, kind: .coin)
            var counts = [0, 0]
            var sameAsPrev = 0
            var prevFace = session.lastSettledFaces[0]
            let n = 400

            for _ in 0..<n {
                guard case .started = session.requestRoll(input: .tapOrShake, material: material, using: &rng) else {
                    Issue.record("Coin roll failed for \(material)")
                    return
                }
                let out = session.step(deltaTime: 10.0)
                let face = out.settledOutcomes![0].face
                counts[face - 1] += 1
                if face == prevFace { sameAsPrev += 1 }
                prevFace = face
            }

            totalFace1 += counts[0]
            totalSame += sameAsPrev
            totalRolls += n

            let chi2 = pearsonChiSquare(counts)
            let zSame = serialRepeatZScore(sameCount: sameAsPrev, total: n, faceCount: 2)
            #expect(chi2 < 10.83, "Coin \(material) face distribution biased: counts=\(counts), chi2=\(chi2)")
            #expect(abs(zSame) < 3.3, "Coin \(material) serial correlation biased: same=\(sameAsPrev)/\(n), z=\(zSame)")
        }

        let face1Rate = Double(totalFace1) / Double(totalRolls)
        let sameRate = Double(totalSame) / Double(totalRolls)
        #expect(abs(face1Rate - 0.5) < 0.045, "Combined coin face1 rate \(face1Rate) deviated from 0.50")
        #expect(abs(sameRate - 0.5) < 0.045, "Combined coin same-as-previous rate \(sameRate) deviated from 0.50")
    }

    @Test("All 7 DieKinds stay statistically uniform and serially independent across gummy and heavy metal")
    func allDieKindsUniformityAndSerialIndependence() {
        // Conservative p = 0.001 chi-square upper bounds for df = 1, 3, 5, 7, 11, 19
        let chi2LimitByFaces: [Int: Double] = [
            2: 10.83,
            4: 16.27,
            6: 20.52,
            8: 24.32,
            12: 31.26,
            20: 43.82,
        ]

        for (kindIdx, kind) in DieKind.allCases.enumerated() {
            let n = max(240, kind.faceCount * 24)
            let chi2Limit = chi2LimitByFaces[kind.faceCount] ?? 45.0

            for (matIdx, material) in [DiceMaterialKind.gummy, .metal].enumerated() {
                var rng = SeededGenerator(seed: UInt64(20270101 + kindIdx * 1009 + matIdx * 313))
                let session = MultiDicePhysicsSession(count: 1, kind: kind)
                var counts = Array(repeating: 0, count: kind.faceCount)
                var sameAsPrev = 0
                var prevFace = session.lastSettledFaces[0]

                for _ in 0..<n {
                    guard case .started = session.requestRoll(input: .tapOrShake, material: material, using: &rng) else {
                        Issue.record("Roll failed for \(kind)/\(material)")
                        return
                    }
                    let out = session.step(deltaTime: 10.0)
                    let face = out.settledOutcomes![0].face
                    counts[face - 1] += 1
                    if face == prevFace { sameAsPrev += 1 }
                    prevFace = face
                }

                let chi2 = pearsonChiSquare(counts)
                let zSame = serialRepeatZScore(sameCount: sameAsPrev, total: n, faceCount: kind.faceCount)
                #expect(chi2 < chi2Limit, "\(kind)/\(material) chi2=\(chi2) exceeded \(chi2Limit); counts=\(counts)")
                #expect(abs(zSame) < 3.4, "\(kind)/\(material) serial repeat z=\(zSame) (\(sameAsPrev)/\(n))")
            }
        }
    }

    @Test("Gentle flicks, fixed-power charge releases, and 3-dice throws prevent face control and remain uniform")
    func gentleFlickChargeAndMultiDiceFairness() {
        let gentleFlickCases: [(DieKind, DiceMaterialKind, Double)] = [
            (.coin, .gummy, 10.83),
            (.d4, .gummy, 16.27),
            (.pips, .gummy, 20.52),
            (.pips, .metal, 20.52),
            (.d12, .metal, 31.26),
        ]

        for (idx, item) in gentleFlickCases.enumerated() {
            let (kind, material, chi2Limit) = item
            var rng = SeededGenerator(seed: UInt64(55100 + idx * 421))
            let session = MultiDicePhysicsSession(count: 1, kind: kind)
            var counts = Array(repeating: 0, count: kind.faceCount)
            var sameAsPrev = 0
            var prevFace = session.lastSettledFaces[0]
            let n = max(240, kind.faceCount * 24)

            for _ in 0..<n {
                _ = session.requestRoll(
                    input: .flick(velocityXZ: SIMD2<Float>(0, -0.25), targetIndex: nil),
                    material: material,
                    using: &rng
                )
                let face = session.step(deltaTime: 10.0).settledOutcomes![0].face
                counts[face - 1] += 1
                if face == prevFace { sameAsPrev += 1 }
                prevFace = face
            }

            let chi2 = pearsonChiSquare(counts)
            let zSame = serialRepeatZScore(sameCount: sameAsPrev, total: n, faceCount: kind.faceCount)
            #expect(chi2 < chi2Limit, "Gentle flick \(kind)/\(material) chi2=\(chi2); counts=\(counts)")
            #expect(abs(zSame) < 3.4, "Gentle flick \(kind)/\(material) serial z=\(zSame) (\(sameAsPrev)/\(n))")
        }

        // Fixed-power charge release on heavy metal (previously coupled vy & spinMag)
        for (idx, kind) in [DieKind.coin, .pips].enumerated() {
            var rng = SeededGenerator(seed: UInt64(77200 + idx * 617))
            let session = MultiDicePhysicsSession(count: 1, kind: kind)
            var counts = Array(repeating: 0, count: kind.faceCount)
            var sameAsPrev = 0
            var prevFace = session.lastSettledFaces[0]
            let n = 240

            for _ in 0..<n {
                _ = session.requestRoll(input: .chargeRelease(power: 0.5, targetIndex: nil), material: .metal, using: &rng)
                let face = session.step(deltaTime: 10.0).settledOutcomes![0].face
                counts[face - 1] += 1
                if face == prevFace { sameAsPrev += 1 }
                prevFace = face
            }

            let chi2Limit: Double = (kind == .coin) ? 10.83 : 20.52
            let chi2 = pearsonChiSquare(counts)
            let zSame = serialRepeatZScore(sameCount: sameAsPrev, total: n, faceCount: kind.faceCount)
            #expect(chi2 < chi2Limit, "ChargeRelease \(kind)/metal chi2=\(chi2); counts=\(counts)")
            #expect(abs(zSame) < 3.4, "ChargeRelease \(kind)/metal serial z=\(zSame)")
        }

        // 3-dice shared bowl collisions preserve uniformity & independence
        for (idx, kind) in [DieKind.coin, .pips].enumerated() {
            var rng = SeededGenerator(seed: UInt64(88300 + idx * 911))
            let session = MultiDicePhysicsSession(count: 3, kind: kind)
            var counts = Array(repeating: 0, count: kind.faceCount)
            var sameAsPrev = 0
            var prevFaces = session.lastSettledFaces
            let throwsCount = 120

            for _ in 0..<throwsCount {
                _ = session.requestRoll(input: .tapOrShake, material: .gummy, using: &rng)
                let faces = session.step(deltaTime: 10.0).settledOutcomes!.map(\.face)
                for i in 0..<3 {
                    counts[faces[i] - 1] += 1
                    if faces[i] == prevFaces[i] { sameAsPrev += 1 }
                }
                prevFaces = faces
            }

            let total = throwsCount * 3
            let chi2Limit: Double = (kind == .coin) ? 10.83 : 20.52
            let chi2 = pearsonChiSquare(counts)
            let zSame = serialRepeatZScore(sameCount: sameAsPrev, total: total, faceCount: kind.faceCount)
            #expect(chi2 < chi2Limit, "3x \(kind) chi2=\(chi2); counts=\(counts)")
            #expect(abs(zSame) < 3.4, "3x \(kind) serial z=\(zSame)")
        }
    }
}
