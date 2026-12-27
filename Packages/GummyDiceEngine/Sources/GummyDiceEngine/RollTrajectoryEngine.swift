import Foundation
import simd

public enum RollTempoTier: String, Sendable, CaseIterable {
    case quickPop        // 0.65 - 1.05s (25%)
    case standardBounce  // 1.30 - 2.10s (55%)
    case suspenseTease   // 2.60 - 3.80s (20%, anti-fatigue guarded)
    case reducedMotion   // 0.45s smooth accessible flip when Reduce Motion is enabled
}

public enum SuspenseTailKind: String, Sendable {
    case none
    case edgeTeeter      // Balances & teeters twice on a rounded edge before falling flat
    case lastSecondFlip  // Decelerates onto adjacent decoy face (~0.25s), then slowly flips 90°
}

public enum OutcomeMoodTier: String, Sendable {
    case luckySix     // Face 6: crown sparkle + happy mini-hop + confetti/stars
    case poutyOne     // Face 1: gentle squish + side-to-side shiver + tiny water droplets
    case playfulMid   // Faces 2..5: clean jelly bounce + light sugar sparkles

    public static func forFace(_ face: Int) -> OutcomeMoodTier {
        switch face {
        case 6: return .luckySix
        case 1: return .poutyOne
        default: return .playfulMid
        }
    }
}

public struct FeedbackEvent: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case launch
        case bounce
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

    public init(id: Int, time: Double, kind: Kind, intensity: Float) {
        self.id = id
        self.time = time
        self.kind = kind
        self.intensity = intensity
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
    public let startOrientation: simd_quatf
    public let startPositionXZ: SIMD2<Float>
    public let startExtraLift: Float
    public let endOrientation: simd_quatf
    public let decoyOrientation: simd_quatf
    public let peakOffsetXZ: SIMD2<Float>
    public let spinAxis: SIMD3<Float>
    public let fullTurns: Int
    public let bounceCount: Int
    public let wobbleSign: Float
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

/// Pure Swift, UI-independent multi-stage gummy dice trajectory state machine.
/// Instantiated per die so future multi-dice support requires zero engine rewrites.
public final class RollTrajectoryEngine {
    public let edgeLength: Float
    public let cornerRadius: Float
    public let mistapGuardSeconds: Double

    public private(set) var activePlan: RollPlan?
    public private(set) var elapsed: Double = 0
    public private(set) var lastSettledFace: Int
    public private(set) var streakCount: Int = 0
    public private(set) var previousWasSuspense: Bool = false
    public private(set) var currentPose: DicePose

    private var firedEventIDs: Set<Int> = []
    private var idleTime: Double = 0

    public init(
        edgeLength: Float = 0.06,
        cornerRadius: Float = 0.015,
        initialFace: Int = 6,
        mistapGuardSeconds: Double = 0.25
    ) {
        self.edgeLength = edgeLength
        self.cornerRadius = cornerRadius
        self.lastSettledFace = initialFace
        self.mistapGuardSeconds = mistapGuardSeconds
        let q = RoundedCubeMath.targetFaceUpQuaternion(face: initialFace)
        self.currentPose = DicePose(
            positionXZ: .zero,
            elevationY: RoundedCubeMath.supportHeight(orientation: q, edgeLength: edgeLength, cornerRadius: cornerRadius),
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

    /// Triggers a fair-outcome-first roll, seamlessly continuing from current 3D pose on mid-air interrupt.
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

        // Strict independent uniform 1/6 outcome first
        let targetFace = forcedFace ?? Int.random(in: 1...6, using: &rng)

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

        let duration: Double
        let tail: SuspenseTailKind
        let bounceCount: Int
        let fullTurns: Int

        switch tier {
        case .reducedMotion:
            duration = 0.45
            tail = .none
            bounceCount = 1
            fullTurns = 0
        case .quickPop:
            duration = Double.random(in: 0.65...1.05, using: &rng)
            tail = .none
            bounceCount = 2
            fullTurns = 2
        case .standardBounce:
            duration = Double.random(in: 1.30...2.10, using: &rng)
            tail = .none
            bounceCount = 3
            fullTurns = 3
        case .suspenseTease:
            duration = Double.random(in: 2.60...3.80, using: &rng)
            tail = forcedTail ?? (Bool.random(using: &rng) ? .edgeTeeter : .lastSecondFlip)
            bounceCount = 3
            fullTurns = 4
        }

        // Clamped settled yaw within ±18° for crisp 70° overhead readability
        let yaw = Float.random(in: -18...18, using: &rng) * (.pi / 180)
        let endQ = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            * RoundedCubeMath.targetFaceUpQuaternion(face: targetFace)

        // 90° adjacent decoy face for Last-Second Flip
        let flipAxis = Bool.random(using: &rng)
            ? SIMD3<Float>(Bool.random(using: &rng) ? 1 : -1, 0, 0)
            : SIMD3<Float>(0, 0, Bool.random(using: &rng) ? 1 : -1)
        let decoyQ = simd_quatf(angle: .pi / 2, axis: flipAxis) * endQ

        // Gentle horizontal wander (≤ 0.45 × edgeLength), recentering cleanly on settle
        let wanderAngle = Float.random(in: 0..<(2 * .pi), using: &rng)
        let wanderRadius = tier == .reducedMotion
            ? 0
            : Float.random(in: 0.14...0.45, using: &rng) * edgeLength
        let peakOffset = SIMD2<Float>(cos(wanderAngle) * wanderRadius, sin(wanderAngle) * wanderRadius)

        let rawAxis = SIMD3<Float>(
            (Bool.random(using: &rng) ? 1 : -1) * Float.random(in: 0.55...1.0, using: &rng),
            Float.random(in: -0.35...0.35, using: &rng),
            (Bool.random(using: &rng) ? 1 : -1) * Float.random(in: 0.55...1.0, using: &rng)
        )
        let spinAxis = simd_normalize(rawAxis)

        let curSupport = RoundedCubeMath.supportHeight(
            orientation: currentPose.orientation,
            edgeLength: edgeLength,
            cornerRadius: cornerRadius
        )
        let startExtraLift = max(0, currentPose.elevationY - curSupport)

        let events = Self.buildFeedbackTimeline(
            duration: duration,
            tier: tier,
            tail: tail,
            bounceCount: bounceCount,
            targetFace: targetFace
        )

        let plan = RollPlan(
            targetFace: targetFace,
            tier: tier,
            suspenseTail: tail,
            duration: duration,
            startOrientation: currentPose.orientation,
            startPositionXZ: currentPose.positionXZ,
            startExtraLift: startExtraLift,
            endOrientation: endQ,
            decoyOrientation: decoyQ,
            peakOffsetXZ: peakOffset,
            spinAxis: spinAxis,
            fullTurns: fullTurns,
            bounceCount: bounceCount,
            wobbleSign: Bool.random(using: &rng) ? 1 : -1,
            events: events
        )

        self.activePlan = plan
        self.elapsed = 0
        self.firedEventIDs.removeAll(keepingCapacity: true)
        self.previousWasSuspense = (tier == .suspenseTease)
        return .started(plan: plan, interruptedMidAir: wasRolling)
    }

    /// Convenience overload using Swift's cryptographic-grade `SystemRandomNumberGenerator`.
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

    /// Advances trajectory by `dt` seconds. Call every render frame from `SceneEvents.Update`.
    public func step(deltaTime dt: Double, reduceMotion: Bool = false) -> RollStepOutput {
        guard let plan = activePlan else {
            // Subtle cute breathing idle on tabletop (disabled under Reduce Motion)
            idleTime += dt
            let breathSy: Float = reduceMotion ? 1.0 : (1.0 + Float(sin(idleTime * 2.2)) * 0.015)
            let scale = RoundedCubeMath.volumePreservingScale(sy: breathSy)
            let support = RoundedCubeMath.supportHeight(
                orientation: currentPose.orientation,
                edgeLength: edgeLength,
                cornerRadius: cornerRadius
            )
            currentPose = DicePose(
                positionXZ: .zero,
                elevationY: support,
                orientation: currentPose.orientation,
                scale: scale,
                lowestPointY: 0,
                phase: "idle"
            )
            return RollStepOutput(pose: currentPose, firedEvents: [], settledOutcome: nil)
        }

        elapsed = min(elapsed + dt, plan.duration)
        let u = Float(elapsed / plan.duration)

        var fired: [FeedbackEvent] = []
        for ev in plan.events where !firedEventIDs.contains(ev.id) && elapsed >= ev.time {
            firedEventIDs.insert(ev.id)
            fired.append(ev)
        }

        var q = plan.endOrientation
        var extraLift: Float = 0
        var sy: Float = 1.0
        var posXZ = SIMD2<Float>.zero
        var phase = "tumble"

        if plan.tier == .reducedMotion {
            phase = "reducedMotionFlip"
            let smooth = u * u * (3 - 2 * u)
            q = simd_slerp(plan.startOrientation, plan.endOrientation, smooth)
            extraLift = sin(u * .pi) * edgeLength * 0.22
            sy = 1.0 - sin(u * .pi) * 0.05
        } else {
            let settleStart: Float = plan.tier == .suspenseTease ? 0.62 : 0.76
            if u < 0.07 && plan.startExtraLift < edgeLength * 0.02 {
                phase = "anticipation"
                let p = u / 0.07
                q = plan.startOrientation
                sy = 1.0 - sin(p * .pi) * 0.18
                posXZ = plan.startPositionXZ
            } else if u < settleStart {
                phase = "ballisticBounces"
                let t = (u - 0.07) / (settleStart - 0.07)
                let easeOut = 1.0 - pow(1.0 - t, 2.2)

                let wanderEnv = sin(t * .pi)
                posXZ = simd_mix(plan.startPositionXZ, .zero, SIMD2<Float>(repeating: easeOut))
                    + plan.peakOffsetXZ * wanderEnv

                let hopPos = t * Float(plan.bounceCount)
                let hopIdx = Int(floor(hopPos))
                let hopLocal = hopPos - Float(hopIdx)
                let baseAmp = edgeLength * 1.32 * pow(0.46, Float(hopIdx))
                let carriedLift = hopIdx == 0 ? plan.startExtraLift * (1.0 - hopLocal) : 0
                extraLift = max(0, sin(hopLocal * .pi) * baseAmp + carriedLift)

                if hopLocal < 0.12 && hopIdx > 0 {
                    sy = 1.0 - sin((hopLocal / 0.12) * .pi) * 0.25
                } else if extraLift > edgeLength * 0.30 {
                    sy = 1.0 + min(0.14, (extraLift / edgeLength) * 0.07)
                }

                let destinationQ = plan.suspenseTail == .lastSecondFlip ? plan.decoyOrientation : plan.endOrientation
                let baseQ = simd_slerp(plan.startOrientation, destinationQ, easeOut)
                let remainingSpin = (1.0 - easeOut) * Float(plan.fullTurns) * 2.0 * .pi
                q = simd_quatf(angle: remainingSpin, axis: plan.spinAxis) * baseQ
            } else {
                let t = (u - settleStart) / (1.0 - settleStart)
                posXZ = .zero
                if plan.suspenseTail == .edgeTeeter && t < 0.65 {
                    phase = "suspenseEdgeTeeter"
                    let wt = t / 0.65
                    let angle = sin(wt * .pi * 3.5) * (1.0 - wt) * 0.56 * plan.wobbleSign
                    q = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 0, 1)) * plan.endOrientation
                    sy = 1.0 - abs(sin(wt * .pi * 3.5)) * 0.06
                } else if plan.suspenseTail == .lastSecondFlip && t < 0.68 {
                    phase = "suspenseLastSecondFlip"
                    let ft = t / 0.68
                    if ft < 0.32 {
                        let wobble = sin((ft / 0.32) * .pi) * 0.08
                        q = simd_quatf(angle: wobble, axis: SIMD3<Float>(1, 0, 0)) * plan.decoyOrientation
                    } else {
                        let rollT = (ft - 0.32) / 0.68
                        let smooth = rollT * rollT * (3.0 - 2.0 * rollT)
                        q = simd_slerp(plan.decoyOrientation, plan.endOrientation, smooth)
                    }
                } else {
                    let settleT = plan.tier == .suspenseTease ? max(0, (t - 0.66) / 0.34) : t
                    q = plan.endOrientation
                    if plan.targetFace == 6 && settleT > 0.45 {
                        phase = "easterEgg6Hop"
                        let hop = (settleT - 0.45) / 0.55
                        extraLift = sin(hop * .pi) * edgeLength * 0.22
                        sy = 1.0 + sin(hop * .pi * 2.0) * 0.14
                    } else if plan.targetFace == 1 && settleT > 0.35 {
                        phase = "easterEgg1Shiver"
                        let sh = (settleT - 0.35) / 0.65
                        let amp: Float = (streakCount >= 2 && lastSettledFace == 1) ? 0.095 : 0.065
                        sy = 0.87 + sh * 0.13
                        posXZ.x = sin(sh * .pi * 6.0) * (1.0 - sh) * edgeLength * amp
                    } else {
                        phase = "jellySettle"
                        sy = 1.0 - sin(settleT * 22.0) * exp(-settleT * 4.2) * 0.28
                    }
                }
            }
        }

        let supportY = RoundedCubeMath.supportHeight(orientation: q, edgeLength: edgeLength, cornerRadius: cornerRadius)
        let scale = RoundedCubeMath.volumePreservingScale(sy: sy)
        let lowestY = extraLift * scale.y

        currentPose = DicePose(
            positionXZ: posXZ,
            elevationY: supportY + extraLift,
            orientation: q,
            scale: scale,
            lowestPointY: lowestY,
            phase: phase
        )

        if elapsed >= plan.duration {
            // Only completed settled rolls update StreakCount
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
                mood: OutcomeMoodTier.forFace(plan.targetFace),
                tier: plan.tier
            )
            activePlan = nil
            let finalSupport = RoundedCubeMath.supportHeight(
                orientation: plan.endOrientation,
                edgeLength: edgeLength,
                cornerRadius: cornerRadius
            )
            currentPose = DicePose(
                positionXZ: .zero,
                elevationY: finalSupport,
                orientation: plan.endOrientation,
                scale: SIMD3<Float>(repeating: 1),
                lowestPointY: 0,
                phase: "settled"
            )
            return RollStepOutput(pose: currentPose, firedEvents: fired, settledOutcome: settled)
        }

        return RollStepOutput(pose: currentPose, firedEvents: fired, settledOutcome: nil)
    }

    public static func buildFeedbackTimeline(
        duration: Double,
        tier: RollTempoTier,
        tail: SuspenseTailKind,
        bounceCount: Int,
        targetFace: Int
    ) -> [FeedbackEvent] {
        if tier == .reducedMotion {
            return [
                FeedbackEvent(id: 0, time: 0.02, kind: .launch, intensity: 0.25),
                FeedbackEvent(id: 1, time: duration * 0.92, kind: .settle, intensity: 0.42),
            ]
        }

        var list: [FeedbackEvent] = []
        func append(_ time: Double, _ kind: FeedbackEvent.Kind, _ intensity: Float) {
            list.append(FeedbackEvent(id: list.count, time: time, kind: kind, intensity: intensity))
        }

        append(duration * 0.07, .launch, 0.55)
        let settleStart = tier == .suspenseTease ? 0.62 : 0.76
        for i in 1..<bounceCount {
            let t = 0.07 + (settleStart - 0.07) * (Double(i) / Double(bounceCount))
            append(duration * t, .bounce, Float(0.82 * pow(0.62, Double(i - 1))))
        }

        let tailSpan = 1.0 - settleStart
        if tail == .edgeTeeter {
            append(duration * (settleStart + tailSpan * 0.22), .teeterTick, 0.28)
            append(duration * (settleStart + tailSpan * 0.48), .teeterTick, 0.22)
        } else if tail == .lastSecondFlip {
            append(duration * (settleStart + tailSpan * 0.36), .flipCrest, 0.38)
        }

        let settleTime = tier == .suspenseTease
            ? duration * (settleStart + tailSpan * 0.66)
            : duration * settleStart
        append(settleTime, .settle, 0.90)

        if targetFace == 6 {
            append(min(duration, settleTime + 0.08), .easterEgg6, 0.65)
        } else if targetFace == 1 {
            append(min(duration, settleTime + 0.10), .easterEgg1, 0.35)
        }
        return list
    }
}
