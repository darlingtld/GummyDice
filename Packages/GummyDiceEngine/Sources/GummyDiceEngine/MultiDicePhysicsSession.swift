import Foundation
import simd

/// User gesture input driving a causal multi-body throw inside the bowl (Q1/Q5/Q6).
public enum ThrowInput: Sendable, Equatable {
    /// Quick tap or device shake: throws all dice with lively natural velocity.
    case tapOrShake
    /// Finger flick projected onto bowl XZ plane (in m/s). `targetIndex != nil` flicks only that die.
    case flick(velocityXZ: SIMD2<Float>, targetIndex: Int?)
    /// Long-press charge release (`power` in `0...1`). `targetIndex != nil` launches only that die.
    case chargeRelease(power: Float, targetIndex: Int?)
}

/// Output of one render-frame step of `MultiDicePhysicsSession`.
public struct MultiDiceStepOutput: Sendable {
    public let poses: [DicePose]
    public let firedEvents: [FeedbackEvent]
    public let settledOutcomes: [SettledOutcome]?
}

/// Result of requesting a multi-body throw.
public enum MultiDiceRollStartResult: Sendable {
    case started(duration: Double, events: [FeedbackEvent])
    case ignoredMistap
}

/// Pure-Swift shared-bowl multi-dice physics session managing position continuity (Q9),
/// pure causal throws without post-hoc face swapping (Q5/Q8), and fine-grained audio/haptic timelines (Q10).
public final class MultiDicePhysicsSession {
    public let count: Int
    public let kind: DieKind
    public let geometry: DieGeometry
    public let bowl: BowlGeometry
    public let mistapGuardSeconds: Double

    public private(set) var currentPoses: [DicePose]
    public private(set) var lastSettledFaces: [Int]
    public private(set) var singleDieStreakCount: Int = 1
    public private(set) var isRolling: Bool = false
    public private(set) var elapsed: Double = 0

    private struct ActiveSimulation {
        let keyframes: [MultiBodyKeyframe]
        let events: [FeedbackEvent]
        let duration: Double
        let settledFaces: [Int]
        var nextEventIndex: Int = 0
        var keyframeCursor: Int = 0
    }

    private var activeSim: ActiveSimulation?
    private var defaultRng = SystemRandomNumberGenerator()

    public init(
        count: Int,
        kind: DieKind = .pips,
        bowl: BowlGeometry = .standard,
        mistapGuardSeconds: Double = 0.20
    ) {
        let clamped = min(max(count, MultiDiceLayout.supportedCounts.lowerBound), MultiDiceLayout.supportedCounts.upperBound)
        let layout = MultiDiceLayout.layout(count: clamped)
        let geo = DieGeometry.make(kind: kind, edgeLength: layout.edgeLength, cornerRadius: layout.cornerRadius)

        self.count = clamped
        self.kind = kind
        self.geometry = geo
        self.bowl = bowl
        self.mistapGuardSeconds = mistapGuardSeconds

        let initialFaces: [Int]
        if kind == .coin {
            initialFaces = Array([1, 2, 1].prefix(clamped))
        } else {
            initialFaces = Array([kind.faceCount, max(1, kind.faceCount / 2), max(1, kind.faceCount - 1)].prefix(clamped))
        }
        self.lastSettledFaces = initialFaces

        self.currentPoses = zip(layout.homeOffsets, initialFaces).map { home, face in
            let q = geo.restingOrientation(value: face)
            let floorY = bowl.floorHeight(atRadius: simd_length(home))
            return DicePose(
                positionXZ: home,
                elevationY: floorY + geo.supportHeight(orientation: q),
                orientation: q,
                scale: SIMD3<Float>(repeating: 1),
                lowestPointY: 0,
                phase: "idle"
            )
        }
    }

    @discardableResult
    public func requestRoll(
        input: ThrowInput,
        material: DiceMaterialKind,
        reduceMotion: Bool = false
    ) -> MultiDiceRollStartResult {
        requestRoll(input: input, material: material, reduceMotion: reduceMotion, using: &defaultRng)
    }

    @discardableResult
    public func requestRoll<R: RandomNumberGenerator>(
        input: ThrowInput,
        material: DiceMaterialKind,
        reduceMotion: Bool = false,
        using rng: inout R
    ) -> MultiDiceRollStartResult {
        if activeSim != nil && elapsed < mistapGuardSeconds {
            return .ignoredMistap
        }

        if reduceMotion {
            let sim = buildReducedMotionSim(using: &rng)
            activeSim = sim
            isRolling = true
            elapsed = 0
            return .started(duration: sim.duration, events: sim.events)
        }

        let matProf = MaterialPhysicsProfile.profile(for: material)
        let shapeProf = ShapePhysicsProfile.profile(for: kind)
        // Heavier materials (brass) jump slightly lower on the same tap impulse, lighter gummy pops higher
        let hopMassFactor = pow(1.0 / matProf.massScale, 0.22)

        var initialStates: [BodyInitialState] = []
        initialStates.reserveCapacity(count)

        for i in 0..<count {
            let pose = currentPoses[i]
            let startPos = SIMD3<Float>(pose.positionXZ.x, pose.elevationY, pose.positionXZ.y)

            let isActive: Bool
            switch input {
            case .tapOrShake:
                isActive = true
            case .flick(_, let target):
                isActive = (target == nil || target == i)
            case .chargeRelease(_, let target):
                isActive = (target == nil || target == i)
            }

            if !isActive {
                // Stationary die stays live in the shared bowl so flicked dice can smash into it!
                initialStates.append(BodyInitialState(
                    position: startPos,
                    orientation: pose.orientation,
                    linearVelocity: .zero,
                    angularVelocity: .zero
                ))
                continue
            }

            var linVel = SIMD3<Float>.zero
            var angVel = SIMD3<Float>.zero

            switch input {
            case .tapOrShake:
                let energy = Float.random(in: 0.72...1.24, using: &rng)
                let vy = Float.random(in: 0.74...1.06, using: &rng) * energy * shapeProf.upwardBoost * hopMassFactor
                let horizSpeed = Float.random(in: 0.22...0.58, using: &rng) * energy
                // Bias throw slightly inward if currently near the rim, with natural angular spread
                let rho = simd_length(pose.positionXZ)
                let baseAngle: Float
                if rho > bowl.innerRimRadius * 0.45 {
                    let inward = atan2(-pose.positionXZ.y, -pose.positionXZ.x)
                    baseAngle = inward + Float.random(in: -0.95...0.95, using: &rng)
                } else {
                    baseAngle = Float.random(in: 0...(2.0 * .pi), using: &rng)
                }
                linVel = SIMD3<Float>(cos(baseAngle) * horizSpeed, vy, sin(baseAngle) * horizSpeed)

                let spinMag = Float.random(in: 30...54, using: &rng) * energy * shapeProf.spinBoost
                let axis = randomTumbleAxis(using: &rng, preferHorizontal: kind == .coin)
                angVel = axis * spinMag

            case .flick(let velocityXZ, _):
                let rawSpeed = simd_length(velocityXZ)
                let clampedSpeed = min(max(rawSpeed, 0.20), 1.75)
                let dirXZ: SIMD2<Float> = rawSpeed > 1e-4 ? (velocityXZ / rawSpeed) : SIMD2<Float>(0, -1)
                let speedNorm = min(1.0, clampedSpeed / 1.45)

                // Micro-perturbation preserves causal direction while preventing mechanical repeatability (Q5)
                let jitterX = Float.random(in: -0.03...0.03, using: &rng)
                let jitterZ = Float.random(in: -0.03...0.03, using: &rng)
                let vy = (0.30 + speedNorm * 0.88) * shapeProf.upwardBoost * hopMassFactor
                linVel = SIMD3<Float>(
                    dirXZ.x * clampedSpeed + jitterX,
                    vy,
                    dirXZ.y * clampedSpeed + jitterZ
                )

                // Natural forward roll axis perpendicular to flick direction: `(dirZ, 0, -dirX)`
                let rollAxis = SIMD3<Float>(dirXZ.y, 0, -dirXZ.x)
                let rollSpin = (14.0 + speedNorm * 44.0) * shapeProf.spinBoost
                let microSpin = SIMD3<Float>(
                    Float.random(in: -2.2...2.2, using: &rng),
                    Float.random(in: -5.5...5.5, using: &rng),
                    Float.random(in: -2.2...2.2, using: &rng)
                )
                angVel = rollAxis * rollSpin + microSpin

            case .chargeRelease(let rawPower, _):
                let p = min(max(rawPower, 0.0), 1.0)
                let power = 0.78 + p * 0.85
                let vy = (0.86 + p * 0.56) * shapeProf.upwardBoost * hopMassFactor
                let horizSpeed = (0.34 + p * 0.78) * Float.random(in: 0.85...1.15, using: &rng)
                let angle = Float.random(in: 0...(2.0 * .pi), using: &rng)
                linVel = SIMD3<Float>(cos(angle) * horizSpeed, vy, sin(angle) * horizSpeed)

                let spinMag = (38.0 + p * 34.0) * power * shapeProf.spinBoost
                let axis = randomTumbleAxis(using: &rng, preferHorizontal: kind == .coin)
                angVel = axis * spinMag
            }

            initialStates.append(BodyInitialState(
                position: startPos,
                orientation: pose.orientation,
                linearVelocity: linVel,
                angularVelocity: angVel
            ))
        }

        let simResult = MultiBodyDiceSimulator.simulate(
            initialStates: initialStates,
            geometry: geometry,
            material: material,
            bowl: bowl,
            maxDuration: 4.5
        )

        let events = buildFeedbackTimeline(from: simResult)
        let active = ActiveSimulation(
            keyframes: simResult.keyframes,
            events: events,
            duration: simResult.duration,
            settledFaces: simResult.settledFaces
        )
        activeSim = active
        isRolling = true
        elapsed = 0

        return .started(duration: simResult.duration, events: events)
    }

    public func step(deltaTime: TimeInterval) -> MultiDiceStepOutput {
        guard var sim = activeSim else {
            return MultiDiceStepOutput(poses: currentPoses, firedEvents: [], settledOutcomes: nil)
        }

        let dt = max(0, deltaTime)
        elapsed += dt

        var fired: [FeedbackEvent] = []
        while sim.nextEventIndex < sim.events.count && sim.events[sim.nextEventIndex].time <= elapsed {
            fired.append(sim.events[sim.nextEventIndex])
            sim.nextEventIndex += 1
        }

        if elapsed >= sim.duration {
            // Drain remaining post-settle celebratory events
            while sim.nextEventIndex < sim.events.count {
                fired.append(sim.events[sim.nextEventIndex])
                sim.nextEventIndex += 1
            }

            if let last = sim.keyframes.last {
                currentPoses = last.poses
            }

            if count == 1 {
                if sim.settledFaces[0] == lastSettledFaces[0] {
                    singleDieStreakCount += 1
                } else {
                    singleDieStreakCount = 1
                }
            } else {
                singleDieStreakCount = 1
            }
            lastSettledFaces = sim.settledFaces

            let outcomes = sim.settledFaces.map { face in
                SettledOutcome(
                    face: face,
                    streakCount: count == 1 ? singleDieStreakCount : 1,
                    mood: OutcomeMoodTier.forValue(face, kind: kind),
                    tier: .standardBounce
                )
            }

            activeSim = nil
            isRolling = false
            return MultiDiceStepOutput(poses: currentPoses, firedEvents: fired, settledOutcomes: outcomes)
        }

        let poses = sampleKeyframes(sim.keyframes, at: elapsed, cursor: &sim.keyframeCursor)
        currentPoses = poses
        activeSim = sim
        return MultiDiceStepOutput(poses: poses, firedEvents: fired, settledOutcomes: nil)
    }

    // MARK: - Helpers

    private func sampleKeyframes(
        _ frames: [MultiBodyKeyframe],
        at time: Double,
        cursor: inout Int
    ) -> [DicePose] {
        guard !frames.isEmpty else { return currentPoses }
        if time <= frames[0].time { return frames[0].poses }
        if time >= frames[frames.count - 1].time { return frames[frames.count - 1].poses }

        if cursor >= frames.count - 1 || frames[cursor].time > time {
            cursor = 0
        }
        while cursor + 1 < frames.count && frames[cursor + 1].time < time {
            cursor += 1
        }
        let a = frames[cursor]
        let b = frames[min(cursor + 1, frames.count - 1)]
        let span = max(b.time - a.time, 1e-6)
        let alpha = Float(min(max((time - a.time) / span, 0), 1))

        return zip(a.poses, b.poses).map { pa, pb in
            let xz = pa.positionXZ + (pb.positionXZ - pa.positionXZ) * alpha
            let q = simd_slerp(pa.orientation, pb.orientation, alpha)
            let floorY = bowl.floorHeight(atRadius: simd_length(xz))
            let support = floorY + geometry.supportHeight(orientation: q)
            let y = max(pa.elevationY + (pb.elevationY - pa.elevationY) * alpha, support)
            let sc = pa.scale + (pb.scale - pa.scale) * alpha
            return DicePose(
                positionXZ: xz,
                elevationY: y,
                orientation: q,
                scale: sc,
                lowestPointY: max(0, y - support),
                phase: pb.phase
            )
        }
    }

    private func buildFeedbackTimeline(from sim: MultiBodySimulationResult) -> [FeedbackEvent] {
        var events: [FeedbackEvent] = []
        var lastTime: Double = -0.01

        var nextEventID = 0
        func appendMonotonic(_ rawTime: Double, _ kind: FeedbackEvent.Kind, _ intensity: Float, azimuth: Float? = nil) {
            let t = max(rawTime, lastTime + 0.002)
            lastTime = t
            events.append(FeedbackEvent(id: nextEventID, time: t, kind: kind, intensity: min(max(intensity, 0.08), 1.0), azimuth: azimuth))
            nextEventID += 1
        }

        appendMonotonic(0.0, .launch, 0.68)

        let sortedImpacts = sim.impacts.sorted { $0.time < $1.time }
        for imp in sortedImpacts {
            let evKind: FeedbackEvent.Kind
            switch imp.kind {
            case .floor: evKind = .bounce
            case .rim: evKind = .rimHit
            case .dieCollision: evKind = .dieCollision
            case .coinFlutter: evKind = .coinFlutter
            }
            appendMonotonic(imp.time, evKind, imp.intensity, azimuth: imp.azimuth)
        }

        // Settle thud at the latest resting instant
        appendMonotonic(sim.duration, .settle, 0.56)

        // Outcome easter-egg chime if any die hit a lucky max (or all hit 1)
        let moods = sim.settledFaces.map { OutcomeMoodTier.forValue($0, kind: kind) }
        if moods.contains(.luckySix) {
            appendMonotonic(sim.duration + 0.04, .easterEgg6, 0.65)
        } else if moods.allSatisfy({ $0 == .poutyOne }) {
            appendMonotonic(sim.duration + 0.05, .easterEgg1, 0.35)
        }

        return events
    }

    private func buildReducedMotionSim<R: RandomNumberGenerator>(using rng: inout R) -> ActiveSimulation {
        let duration = 0.45
        let targetFaces = (0..<count).map { _ in Int.random(in: 1...kind.faceCount, using: &rng) }
        let startPoses = currentPoses
        let endOrientations: [simd_quatf] = targetFaces.map { face in
            let yaw = Float.random(in: -0.25...0.25, using: &rng)
            return simd_normalize(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * geometry.restingOrientation(value: face))
        }

        let steps = 36
        var frames: [MultiBodyKeyframe] = []
        frames.reserveCapacity(steps + 1)
        for s in 0...steps {
            let u = Float(s) / Float(steps)
            let smooth = u * u * (3 - 2 * u)
            let poses: [DicePose] = (0..<count).map { i in
                let q = simd_slerp(startPoses[i].orientation, endOrientations[i], smooth)
                let xz = startPoses[i].positionXZ
                let floorY = bowl.floorHeight(atRadius: simd_length(xz))
                let support = floorY + geometry.supportHeight(orientation: q)
                let lift = sin(u * .pi) * geometry.size * 0.25
                return DicePose(
                    positionXZ: xz,
                    elevationY: support + lift,
                    orientation: q,
                    scale: SIMD3<Float>(repeating: 1),
                    lowestPointY: lift,
                    phase: s == steps ? "settled" : "tumble"
                )
            }
            frames.append(MultiBodyKeyframe(time: Double(u) * duration, poses: poses))
        }

        var events: [FeedbackEvent] = [
            FeedbackEvent(id: 0, time: 0.0, kind: .launch, intensity: 0.55),
            FeedbackEvent(id: 1, time: duration, kind: .settle, intensity: 0.50),
        ]
        let moods = targetFaces.map { OutcomeMoodTier.forValue($0, kind: kind) }
        if moods.contains(.luckySix) {
            events.append(FeedbackEvent(id: 2, time: duration + 0.04, kind: .easterEgg6, intensity: 0.65))
        } else if moods.allSatisfy({ $0 == .poutyOne }) {
            events.append(FeedbackEvent(id: 2, time: duration + 0.05, kind: .easterEgg1, intensity: 0.35))
        }

        return ActiveSimulation(
            keyframes: frames,
            events: events,
            duration: duration,
            settledFaces: targetFaces
        )
    }

    private func randomTumbleAxis<R: RandomNumberGenerator>(
        using rng: inout R,
        preferHorizontal: Bool
    ) -> SIMD3<Float> {
        let theta = Float.random(in: 0...(2.0 * .pi), using: &rng)
        if preferHorizontal {
            // Coin flip spins primarily end-over-end around a horizontal axis
            let ay = Float.random(in: -0.18...0.18, using: &rng)
            return simd_normalize(SIMD3<Float>(cos(theta), ay, sin(theta)))
        }
        let ay = Float.random(in: -0.45...0.45, using: &rng)
        return simd_normalize(SIMD3<Float>(cos(theta), ay, sin(theta)))
    }
}
