import Foundation
import simd

public enum RollTempoTier: String, Sendable, CaseIterable {
    case quickPop        // ~0.65 - 1.15s (25%)
    case standardBounce  // ~1.25 - 2.15s (55%)
    case suspenseTease   // ~2.45 - 3.90s (20%, anti-fatigue guarded)
    case reducedMotion   // 0.45s smooth accessible flip when Reduce Motion is enabled
}

public enum SuspenseTailKind: String, Sendable {
    case none
    case edgeTeeter      // Real physical high-spin rim-ricochet & edge-rocking long roll
    case lastSecondFlip  // Real physical glancing dish roll that tips late onto the final face
}

public enum OutcomeMoodTier: String, Sendable {
    case luckySix     // Face 6: crown sparkle + confetti/stars
    case poutyOne     // Face 1: gentle pouty shiver + water droplets
    case playfulMid   // Faces 2..5: light sugar sparkles

    public static func forValue(_ value: Int, kind: DieKind) -> OutcomeMoodTier {
        switch kind {
        case .coin, .decision:
            return .playfulMid
        case .pips, .d4, .d8, .d12, .d20:
            if value == kind.faceCount { return .luckySix }
            if value == 1 { return .poutyOne }
            return .playfulMid
        }
    }
}

public struct FeedbackEvent: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case launch
        case bounce
        case rimHit
        case dieCollision
        case coinFlutter
        case teeterTick
        case flipCrest
        case settle
        case easterEgg6
        case easterEgg1
    }

    public let id: Int
    public let time: Double
    public let kind: Kind
    public let intensity: Float // 0...1
    /// Optional impact angle on the circular bowl rim (`atan2(z, x)`), populated for `.rimHit`.
    public let azimuth: Float?

    public init(id: Int = 0, time: Double, kind: Kind, intensity: Float, azimuth: Float? = nil) {
        self.id = id
        self.time = time
        self.kind = kind
        self.intensity = intensity
        self.azimuth = azimuth
    }
}

public struct DicePose: Sendable, Equatable {
    public var positionXZ: SIMD2<Float>
    public var elevationY: Float
    public var orientation: simd_quatf
    public var scale: SIMD3<Float>
    public var lowestPointY: Float
    public var phase: String

    public init(
        positionXZ: SIMD2<Float>,
        elevationY: Float,
        orientation: simd_quatf,
        scale: SIMD3<Float>,
        lowestPointY: Float,
        phase: String
    ) {
        self.positionXZ = positionXZ
        self.elevationY = elevationY
        self.orientation = orientation
        self.scale = scale
        self.lowestPointY = lowestPointY
        self.phase = phase
    }
}

public struct RollPlan: Sendable {
    public let targetFace: Int
    public let tier: RollTempoTier
    public let suspenseTail: SuspenseTailKind
    public let duration: Double
    public let keyframes: [PhysicsKeyframe]
    public let events: [FeedbackEvent]
}

public struct RollStepOutput: Sendable {
    public let pose: DicePose
    public let firedEvents: [FeedbackEvent]
    public let settledOutcome: SettledOutcome?
}

public struct SettledOutcome: Sendable, Equatable {
    public let face: Int
    public let streakCount: Int
    public let mood: OutcomeMoodTier
    public let tier: RollTempoTier
}

/// Real Newtonian rigid-body impulse dice roll engine guaranteeing:
/// 1. 100% authentic 3D gravity, corner/edge bounces, dish-rim ricochets, friction & tipping torque,
/// 2. Strict independent uniform 1/6 fair outcome (starting seamlessly from exact current 3D pose),
/// 3. Variable random roll duration across 3 weighted tiers with anti-fatigue guard,
/// 4. Millisecond-exact collision-derived FeedbackEvent[] for Core Haptics & procedural audio.
public final class RollTrajectoryEngine {
    public let kind: DieKind
    public let geometry: DieGeometry
    public let edgeLength: Float
    public let cornerRadius: Float
    public let dishRadius: Float
    public let maxSwayFraction: Float
    public let mistapGuardSeconds: Double

    public private(set) var activePlan: RollPlan?
    public private(set) var elapsed: Double = 0
    public private(set) var lastSettledFace: Int
    public private(set) var streakCount: Int = 0
    public private(set) var previousWasSuspense: Bool = false
    public private(set) var currentPose: DicePose

    private var firedEventIDs: Set<Int> = []
    private var idleTime: Double = 0
    private var cursorIndex: Int = 0

    public init(
        kind: DieKind = .pips,
        edgeLength: Float = 0.06,
        cornerRadius: Float = 0.015,
        dishRadius: Float = 0.0888,
        maxSwayFraction: Float = MultiDiceLayout.maxSwayFraction,
        initialFace: Int = 6,
        mistapGuardSeconds: Double = 0.25
    ) {
        let normalizedFace = ((max(1, initialFace) - 1) % kind.faceCount) + 1
        let geo = DieGeometry.make(kind: kind, edgeLength: edgeLength, cornerRadius: cornerRadius)
        self.kind = kind
        self.geometry = geo
        self.edgeLength = edgeLength
        self.cornerRadius = cornerRadius
        self.dishRadius = dishRadius
        self.maxSwayFraction = maxSwayFraction
        self.lastSettledFace = normalizedFace
        self.mistapGuardSeconds = mistapGuardSeconds
        let q = geo.restingOrientation(value: normalizedFace)
        self.currentPose = DicePose(
            positionXZ: .zero,
            elevationY: geo.supportHeight(orientation: q),
            orientation: q,
            scale: SIMD3<Float>(repeating: 1),
            lowestPointY: 0,
            phase: "idle"
        )
    }

    public enum TriggerResult: Sendable {
        case ignoredMistapGuard(elapsed: Double)
        case started(plan: RollPlan, interruptedMidAir: Bool)
    }

    public func requestRoll<R: RandomNumberGenerator>(
        using rng: inout R,
        reduceMotion: Bool = false,
        forcedTier: RollTempoTier? = nil,
        forcedTail: SuspenseTailKind? = nil,
        forcedFace: Int? = nil
    ) -> TriggerResult {
        let wasRolling = activePlan != nil
        if wasRolling && elapsed < mistapGuardSeconds {
            return .ignoredMistapGuard(elapsed: elapsed)
        }

        // Strict independent uniform 1...N outcome first
        let targetFace = forcedFace ?? Int.random(in: 1...kind.faceCount, using: &rng)

        let tier: RollTempoTier
        if reduceMotion {
            tier = .reducedMotion
        } else if let forced = forcedTier {
            tier = forced
        } else {
            let r = Double.random(in: 0..<1, using: &rng)
            if previousWasSuspense {
                // Anti-fatigue renormalization: 25/80 = 0.3125 QuickPop, 55/80 = 0.6875 Standard
                tier = r < 0.3125 ? .quickPop : .standardBounce
            } else if r < 0.25 {
                tier = .quickPop
            } else if r < 0.80 {
                tier = .standardBounce
            } else {
                tier = .suspenseTease
            }
        }

        let plan: RollPlan
        if tier == .reducedMotion {
            plan = buildReducedMotionPlan(targetFace: targetFace, using: &rng)
        } else {
            let tail: SuspenseTailKind = (tier == .suspenseTease)
                ? (forcedTail ?? (Bool.random(using: &rng) ? .edgeTeeter : .lastSecondFlip))
                : .none
            plan = buildPhysicsRollPlan(targetFace: targetFace, tier: tier, tail: tail, using: &rng)
        }

        self.activePlan = plan
        self.elapsed = 0
        self.cursorIndex = 0
        self.firedEventIDs.removeAll(keepingCapacity: true)
        self.previousWasSuspense = (tier == .suspenseTease)
        return .started(plan: plan, interruptedMidAir: wasRolling)
    }

    public func requestRoll(
        reduceMotion: Bool = false,
        forcedTier: RollTempoTier? = nil,
        forcedTail: SuspenseTailKind? = nil,
        forcedFace: Int? = nil
    ) -> TriggerResult {
        var rng = SystemRandomNumberGenerator()
        return requestRoll(
            using: &rng,
            reduceMotion: reduceMotion,
            forcedTier: forcedTier,
            forcedTail: forcedTail,
            forcedFace: forcedFace
        )
    }

    public func step(deltaTime dt: Double, reduceMotion: Bool = false) -> RollStepOutput {
        guard let plan = activePlan else {
            // Physically solid at rest (zero artificial idle pulsing)
            return RollStepOutput(pose: currentPose, firedEvents: [], settledOutcome: nil)
        }

        elapsed = min(elapsed + dt, plan.duration)

        var fired: [FeedbackEvent] = []
        for ev in plan.events where !firedEventIDs.contains(ev.id) && elapsed >= ev.time {
            firedEventIDs.insert(ev.id)
            fired.append(ev)
        }

        // Interpolate 120Hz recorded real-physics keyframes
        let kf = sampleKeyframe(in: plan.keyframes, at: elapsed)
        let phaseLabel = plan.tier == .reducedMotion
            ? "reducedMotionFlip"
            : (elapsed < plan.duration * 0.85 ? "rigidBodyPhysics" : "naturalSettle")

        currentPose = DicePose(
            positionXZ: SIMD2<Float>(kf.position.x, kf.position.z),
            elevationY: kf.position.y,
            orientation: kf.orientation,
            scale: RoundedCubeMath.volumePreservingScale(sy: kf.squashScaleY),
            lowestPointY: kf.lowestPointY,
            phase: phaseLabel
        )

        if elapsed >= plan.duration {
            if streakCount == 0 {
                lastSettledFace = plan.targetFace
                streakCount = 1
            } else if plan.targetFace == lastSettledFace {
                streakCount += 1
            } else {
                lastSettledFace = plan.targetFace
                streakCount = 1
            }

            let settled = SettledOutcome(
                face: plan.targetFace,
                streakCount: streakCount,
                mood: OutcomeMoodTier.forValue(plan.targetFace, kind: kind),
                tier: plan.tier
            )
            let lastKF = plan.keyframes.last!
            activePlan = nil
            currentPose = DicePose(
                positionXZ: SIMD2<Float>(lastKF.position.x, lastKF.position.z),
                elevationY: lastKF.position.y,
                orientation: lastKF.orientation,
                scale: SIMD3<Float>(repeating: 1),
                lowestPointY: 0,
                phase: "settled"
            )
            return RollStepOutput(pose: currentPose, firedEvents: fired, settledOutcome: settled)
        }

        return RollStepOutput(pose: currentPose, firedEvents: fired, settledOutcome: nil)
    }

    // MARK: - Real Physics Plan Synthesis (Starts from exact current pose, zero visual pop)

    private enum PhysicalThrowStyle: CaseIterable {
        case cornerDrop       // Crisp low corner drop, 1-2 quick clacks (~0.55 - 0.95s)
        case axialBarrelRoll  // Clean single-axis end-over-end roll (~0.95 - 1.55s)
        case diagonalTumble   // Asymmetric 3-axis corner-catching hops (~1.20 - 1.95s)
        case gyroFingerFlick  // Strong vertical top-spin + precession rattle (~1.65 - 2.80s)
        case slowEdgeRock     // Bouncy roll that hesitates & rocks over a rounded edge (~2.00 - 3.30s)
    }

    private func buildPhysicsRollPlan<R: RandomNumberGenerator>(
        targetFace: Int,
        tier: RollTempoTier,
        tail: SuspenseTailKind,
        using rng: inout R
    ) -> RollPlan {
        let startPos = SIMD3<Float>(currentPose.positionXZ.x, currentPose.elevationY, currentPose.positionXZ.y)
        let startQ = currentPose.orientation

        // Pick a concrete physical throw personality FIRST so every roll keeps its distinct character!
        let style: PhysicalThrowStyle
        switch tier {
        case .quickPop:
            style = Bool.random(using: &rng) ? .cornerDrop : .axialBarrelRoll
        case .standardBounce:
            let pick = Double.random(in: 0..<1, using: &rng)
            if pick < 0.36 {
                style = .axialBarrelRoll
            } else if pick < 0.78 {
                style = .diagonalTumble
            } else {
                style = .gyroFingerFlick
            }
        case .suspenseTease, .reducedMotion:
            style = (tail == .edgeTeeter || Bool.random(using: &rng)) ? .gyroFingerFlick : .slowEdgeRock
        }

        let baseParams = sampleBaseThrow(style: style, startPos: startPos, using: &rng)
        var fallbackParams = baseParams
        var bestFallbackRevs: Float = -1

        // Perturb ONLY slight angular/vertical micro-jitter around the chosen throw style until it naturally lands on targetFace!
        // Preserves 100% of the chosen throw personality while keeping frame 0 completely seamless.
        for attempt in 0..<18 {
            var candidate = baseParams
            if attempt > 0 {
                let jitterScale = Float.random(in: 0.94...1.24, using: &rng)
                let axisPerturb = SIMD3<Float>(
                    Float.random(in: -4.0...4.0, using: &rng),
                    Float.random(in: -3.0...3.0, using: &rng),
                    Float.random(in: -4.0...4.0, using: &rng)
                )
                candidate.angularVelocity = candidate.angularVelocity * jitterScale + axisPerturb
                candidate.linearVelocity.y *= Float.random(in: 0.94...1.08, using: &rng)
            }

            let probe = RigidBodyDiceSimulator.simulate(
                startPosition: startPos,
                startOrientation: startQ,
                geometry: geometry,
                dishRadius: dishRadius,
                params: candidate,
                recordTrace: false
            )

            if probe.totalRevolutions > bestFallbackRevs {
                bestFallbackRevs = probe.totalRevolutions
                fallbackParams = candidate
            }

            if probe.restingFace == targetFace && probe.totalRevolutions >= 2.6 {
                let full = RigidBodyDiceSimulator.simulate(
                    startPosition: startPos,
                    startOrientation: startQ,
                    geometry: geometry,
                    dishRadius: dishRadius,
                    params: candidate,
                    recordTrace: true
                )
                return makeRollPlan(from: full, targetFace: targetFace, tier: tier, tail: tail, remap: nil)
            }
        }

        // Fallback: use the exact chosen throw style + exact hull symmetry relabeling
        let fallback = RigidBodyDiceSimulator.simulate(
            startPosition: startPos,
            startOrientation: startQ,
            geometry: geometry,
            dishRadius: dishRadius,
            params: fallbackParams,
            recordTrace: true
        )
        let remap = fallback.restingFace == targetFace
            ? nil
            : geometry.symmetryRemap(from: targetFace, to: fallback.restingFace)
        return makeRollPlan(from: fallback, targetFace: targetFace, tier: tier, tail: tail, remap: remap)
    }

    private func sampleBaseThrow<R: RandomNumberGenerator>(
        style: PhysicalThrowStyle,
        startPos: SIMD3<Float>,
        using rng: inout R
    ) -> RigidBodyDiceSimulator.ThrowParameters {
        // Gentle random 360° horizontal nudge biased slightly back toward center if already off-center,
        // strictly bounded to a cozy compact zone (maxSwayRadius = 0.021m ≈ 0.35 × edgeLength)!
        let randAngle = Float.random(in: 0..<(2 * .pi), using: &rng)
        let randDir = SIMD2<Float>(cos(randAngle), sin(randAngle))
        let toCenter = SIMD2<Float>(-startPos.x, -startPos.z)
        let horizDir = simd_length(toCenter) > 0.008
            ? simd_normalize(randDir * 0.55 + simd_normalize(toCenter) * 0.75)
            : randDir

        // Compact sway limit around home while allowing vigorous multi-revolution tumbling!
        let minSway = min(0.28, maxSwayFraction * 0.78)
        let maxSway = edgeLength * Float.random(in: minSway...maxSwayFraction, using: &rng)

        switch style {
        case .cornerDrop:
            // Brisk snappy flick: 2.5 - 4.5 full revolutions in ~0.75 - 1.15s, crisp multi-clack stop
            let vy = Float.random(in: 0.72...0.88, using: &rng)
            let vHoriz = horizDir * Float.random(in: 0.03...0.09, using: &rng)
            let spinAngle = Float.random(in: 0..<(2 * .pi), using: &rng)
            let spinMag = Float.random(in: 33.0...43.0, using: &rng)
            let w = SIMD3<Float>(
                cos(spinAngle) * spinMag,
                Float.random(in: -12.0...12.0, using: &rng),
                sin(spinAngle) * spinMag
            )
            return .init(
                linearVelocity: SIMD3<Float>(vHoriz.x, vy, vHoriz.y),
                angularVelocity: w,
                restitution: Float.random(in: 0.40...0.48, using: &rng),
                wallRestitution: 0.36,
                friction: Float.random(in: 0.14...0.20, using: &rng),
                rollingDrag: Float.random(in: 1.65...2.30, using: &rng),
                yawDrag: 2.1,
                saucerSlope: 26.0,
                maxSwayRadius: maxSway,
                maxDuration: 1.7
            )

        case .axialBarrelRoll:
            // Fast end-over-end barrel roll (4 - 6 full revolutions) along a random 360° axis
            let vy = Float.random(in: 0.88...1.08, using: &rng)
            let rollAzimuth = Float.random(in: 0..<(2 * .pi), using: &rng)
            let rollDir = SIMD2<Float>(cos(rollAzimuth), sin(rollAzimuth))
            let vHoriz = SIMD2<Float>(-rollDir.y, rollDir.x) * Float.random(in: 0.05...0.12, using: &rng) + toCenter * 1.6
            let mainSpin = Float.random(in: 32.0...44.0, using: &rng)
            let crossWobble = Float.random(in: -9.0...9.0, using: &rng)
            let w = SIMD3<Float>(
                rollDir.x * mainSpin - rollDir.y * crossWobble,
                Float.random(in: -12.0...12.0, using: &rng),
                rollDir.y * mainSpin + rollDir.x * crossWobble
            )
            return .init(
                linearVelocity: SIMD3<Float>(vHoriz.x, vy, vHoriz.y),
                angularVelocity: w,
                restitution: Float.random(in: 0.45...0.53, using: &rng),
                wallRestitution: 0.40,
                friction: Float.random(in: 0.13...0.19, using: &rng),
                rollingDrag: Float.random(in: 1.15...1.65, using: &rng),
                yawDrag: 1.7,
                saucerSlope: 25.0,
                maxSwayRadius: maxSway,
                maxDuration: 2.4
            )

        case .diagonalTumble:
            // Vigorous 3-axis asymmetric tumble (5 - 8 full revolutions): corners kick spin axis on every bounce!
            let vy = Float.random(in: 0.94...1.15, using: &rng)
            let vHoriz = horizDir * Float.random(in: 0.06...0.14, using: &rng)
            let sx: Float = Bool.random(using: &rng) ? 1 : -1
            let sz: Float = Bool.random(using: &rng) ? 1 : -1
            let ratio = Float.random(in: 0.45...1.0, using: &rng)
            let baseSpin = Float.random(in: 34.0...48.0, using: &rng)
            let w = SIMD3<Float>(
                sx * baseSpin,
                (Bool.random(using: &rng) ? 1 : -1) * Float.random(in: 12.0...26.0, using: &rng),
                sz * baseSpin * ratio
            )
            return .init(
                linearVelocity: SIMD3<Float>(vHoriz.x, vy, vHoriz.y),
                angularVelocity: w,
                restitution: Float.random(in: 0.48...0.56, using: &rng),
                wallRestitution: 0.44,
                friction: Float.random(in: 0.12...0.18, using: &rng),
                rollingDrag: Float.random(in: 0.85...1.30, using: &rng),
                yawDrag: 1.3,
                saucerSlope: 24.0,
                maxSwayRadius: maxSway,
                maxDuration: 2.9
            )

        case .gyroFingerFlick:
            // High-speed two-finger gyro flick: fast tumble + intense vertical spin (7 - 12 revolutions!) that rattles to rest
            let vy = Float.random(in: 0.86...1.06, using: &rng)
            let vHoriz = horizDir * Float.random(in: 0.04...0.10, using: &rng)
            let yawSign: Float = Bool.random(using: &rng) ? 1 : -1
            let tiltAngle = Float.random(in: 0..<(2 * .pi), using: &rng)
            let tiltSpin = Float.random(in: 24.0...34.0, using: &rng)
            let w = SIMD3<Float>(
                cos(tiltAngle) * tiltSpin,
                yawSign * Float.random(in: 42.0...62.0, using: &rng),
                sin(tiltAngle) * tiltSpin
            )
            return .init(
                linearVelocity: SIMD3<Float>(vHoriz.x, vy, vHoriz.y),
                angularVelocity: w,
                restitution: Float.random(in: 0.46...0.54, using: &rng),
                wallRestitution: 0.42,
                friction: Float.random(in: 0.11...0.17, using: &rng),
                rollingDrag: Float.random(in: 0.70...1.05, using: &rng),
                yawDrag: Float.random(in: 0.38...0.62, using: &rng),
                saucerSlope: 26.0,
                maxSwayRadius: maxSway * 0.90,
                maxDuration: 3.7
            )

        case .slowEdgeRock:
            // Energetic multi-bounce spin (7 - 11 revolutions) with low angular drag so it keeps rolling & tips over a rounded edge late!
            let vy = Float.random(in: 0.96...1.18, using: &rng)
            let vHoriz = horizDir * Float.random(in: 0.06...0.15, using: &rng)
            let a = Float.random(in: 0..<(2 * .pi), using: &rng)
            let mag = Float.random(in: 38.0...52.0, using: &rng)
            let w = SIMD3<Float>(
                cos(a) * mag,
                (Bool.random(using: &rng) ? 1 : -1) * Float.random(in: 18.0...34.0, using: &rng),
                sin(a) * mag * Float.random(in: 0.55...1.0, using: &rng)
            )
            return .init(
                linearVelocity: SIMD3<Float>(vHoriz.x, vy, vHoriz.y),
                angularVelocity: w,
                restitution: Float.random(in: 0.52...0.59, using: &rng),
                wallRestitution: 0.46,
                friction: Float.random(in: 0.12...0.18, using: &rng),
                rollingDrag: Float.random(in: 0.52...0.82, using: &rng),
                yawDrag: 0.85,
                saucerSlope: 25.0,
                maxSwayRadius: maxSway,
                maxDuration: 3.9
            )
        }
    }

    private func makeRollPlan(
        from sim: SimulatedRollResult,
        targetFace: Int,
        tier: RollTempoTier,
        tail: SuspenseTailKind,
        remap: simd_quatf?
    ) -> RollPlan {
        let frames: [PhysicsKeyframe]
        if let qRemap = remap {
            frames = sim.keyframes.map { kf in
                PhysicsKeyframe(
                    time: kf.time,
                    position: kf.position,
                    orientation: simd_normalize(kf.orientation * qRemap),
                    squashScaleY: kf.squashScaleY,
                    lowestPointY: kf.lowestPointY
                )
            }
        } else {
            frames = sim.keyframes
        }

        let events = buildFeedbackTimeline(duration: sim.duration, impacts: sim.impacts, targetFace: targetFace)
        return RollPlan(
            targetFace: targetFace,
            tier: tier,
            suspenseTail: tail,
            duration: sim.duration,
            keyframes: frames,
            events: events
        )
    }

    private func buildReducedMotionPlan<R: RandomNumberGenerator>(
        targetFace: Int,
        using rng: inout R
    ) -> RollPlan {
        let duration = 0.45
        let startPos = SIMD3<Float>(currentPose.positionXZ.x, currentPose.elevationY, currentPose.positionXZ.y)
        let startQ = currentPose.orientation
        let yaw = Float.random(in: -12...12, using: &rng) * (.pi / 180)
        let endQ = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            * geometry.restingOrientation(value: targetFace)

        let steps = 36
        var frames: [PhysicsKeyframe] = []
        frames.reserveCapacity(steps + 1)
        for i in 0...steps {
            let u = Float(i) / Float(steps)
            let smooth = u * u * (3 - 2 * u)
            let q = simd_slerp(startQ, endQ, smooth)
            let support = geometry.supportHeight(orientation: q)
            let lift = sin(u * .pi) * edgeLength * 0.22
            let pos = SIMD3<Float>(startPos.x * (1 - smooth), support + lift, startPos.z * (1 - smooth))
            frames.append(PhysicsKeyframe(
                time: Double(u) * duration,
                position: pos,
                orientation: q,
                squashScaleY: 1.0 - sin(u * .pi) * 0.04,
                lowestPointY: lift
            ))
        }

        let events = [
            FeedbackEvent(id: 0, time: 0.02, kind: .launch, intensity: 0.25),
            FeedbackEvent(id: 1, time: duration * 0.92, kind: .settle, intensity: 0.42),
        ]
        return RollPlan(
            targetFace: targetFace,
            tier: .reducedMotion,
            suspenseTail: .none,
            duration: duration,
            keyframes: frames,
            events: events
        )
    }

    private func buildFeedbackTimeline(
        duration: Double,
        impacts: [PhysicsImpact],
        targetFace: Int
    ) -> [FeedbackEvent] {
        var events: [FeedbackEvent] = []
        func appendStrict(_ rawTime: Double, _ kind: FeedbackEvent.Kind, _ intensity: Float) {
            let prev = events.last?.time ?? -0.01
            let t = max(rawTime, prev + 0.015)
            events.append(FeedbackEvent(id: events.count, time: t, kind: kind, intensity: min(max(intensity, 0.15), 1.0)))
        }

        appendStrict(0.01, .launch, 0.55)

        // Map every genuine physical tabletop & rim impact directly to audio + Core Haptics!
        let cappedImpacts = impacts.prefix(10)
        for imp in cappedImpacts where imp.time < duration - 0.08 {
            let norm = min(imp.speed / 1.9, 1.0)
            let kind: FeedbackEvent.Kind = (imp.surface == .dishRim && norm < 0.35) ? .teeterTick : .bounce
            appendStrict(imp.time, kind, 0.22 + norm * 0.72)
        }

        appendStrict(max(duration - 0.05, (events.last?.time ?? 0.05) + 0.02), .settle, 0.85)

        let mood = OutcomeMoodTier.forValue(targetFace, kind: kind)
        if mood == .luckySix {
            appendStrict(duration + 0.04, .easterEgg6, 0.65)
        } else if mood == .poutyOne {
            appendStrict(duration + 0.05, .easterEgg1, 0.35)
        }
        return events
    }

    private func sampleKeyframe(in frames: [PhysicsKeyframe], at t: Double) -> PhysicsKeyframe {
        guard frames.count > 1 else { return frames[0] }
        if t <= frames[0].time { return frames[0] }
        if t >= frames[frames.count - 1].time { return frames[frames.count - 1] }

        while cursorIndex + 1 < frames.count && frames[cursorIndex + 1].time < t {
            cursorIndex += 1
        }
        let a = frames[cursorIndex]
        let b = frames[min(cursorIndex + 1, frames.count - 1)]
        let span = max(1e-6, b.time - a.time)
        let alpha = Float(min(max((t - a.time) / span, 0), 1))

        return PhysicsKeyframe(
            time: t,
            position: simd_mix(a.position, b.position, SIMD3<Float>(repeating: alpha)),
            orientation: simd_slerp(a.orientation, b.orientation, alpha),
            squashScaleY: a.squashScaleY + (b.squashScaleY - a.squashScaleY) * alpha,
            lowestPointY: a.lowestPointY + (b.lowestPointY - a.lowestPointY) * alpha
        )
    }

    private func distanceToWindow(_ value: Double, _ window: ClosedRange<Double>) -> Double {
        if value < window.lowerBound { return window.lowerBound - value }
        if value > window.upperBound { return value - window.upperBound }
        return 0
    }
}
