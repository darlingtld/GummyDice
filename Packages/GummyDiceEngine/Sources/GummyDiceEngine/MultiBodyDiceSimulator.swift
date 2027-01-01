import Foundation
import simd

/// Initial state for one die inside the shared multi-body tray simulation.
public struct BodyInitialState: Sendable {
    public var position: SIMD3<Float>
    public var orientation: simd_quatf
    public var linearVelocity: SIMD3<Float>
    public var angularVelocity: SIMD3<Float>
    /// Optional brief finger-release angular acceleration (rad/s²) applied during `launchAccelWindow`
    /// to replicate two-axis fingertip roll-off and prevent single-axis arcsine bias on low-bounce materials.
    public var launchAngularAccel: SIMD3<Float>
    public var launchAccelWindow: ClosedRange<Double>

    public init(
        position: SIMD3<Float>,
        orientation: simd_quatf,
        linearVelocity: SIMD3<Float>,
        angularVelocity: SIMD3<Float>,
        launchAngularAccel: SIMD3<Float> = .zero,
        launchAccelWindow: ClosedRange<Double> = 0.025...0.075
    ) {
        self.position = position
        self.orientation = orientation
        self.linearVelocity = linearVelocity
        self.angularVelocity = angularVelocity
        self.launchAngularAccel = launchAngularAccel
        self.launchAccelWindow = launchAccelWindow
    }
}

/// Per-die pose snapshot recorded at 120Hz in world tray coordinates.
public struct MultiBodyKeyframe: Sendable {
    public let time: Double
    public let poses: [DicePose]
}

/// Detailed physics event emitted during multi-body simulation.
public struct MultiBodyImpact: Sendable {
    public enum Kind: Sendable, Equatable {
        case floor
        case rim
        case dieCollision
        case coinFlutter
    }

    public let time: Double
    public let kind: Kind
    /// Normalized intensity in `0...1` derived from real closing impulse.
    public let intensity: Float
    /// Impact angle on the circular tray rim (`atan2(z, x)`), populated for `.rim`.
    public let azimuth: Float?
    /// Index of the primary body.
    public let bodyIndex: Int
}

/// Result of one shared-world multi-body rigid-body simulation.
public struct MultiBodySimulationResult: Sendable {
    public let keyframes: [MultiBodyKeyframe]
    public let impacts: [MultiBodyImpact]
    public let duration: Double
    public let settledFaces: [Int]
    public let settledTimes: [Double]
    public let finalPositions: [SIMD3<Float>]
    public let finalOrientations: [simd_quatf]
}

/// First-principles 240Hz Per-Vertex Projected Gauss-Seidel (PGS) rigid-body simulator:
/// - Froude-scaled Earth gravity (`24.0 m/s²` for a 6cm visual die == real `9.81 m/s²` on a 24mm tabletop die)
/// - True per-vertex contact manifolds with exact `r × F` Newtonian torque & accumulated impulse clamping
/// - Multi-corner Coulomb friction cone automatically generating both sliding deceleration and flat-face torsional yaw braking
/// - Exact anisotropic inertia tensor + Euler gyroscopic precession (`-ω × (I ω)`) for thin coins (D2)
/// - Authentic flat tray floor with zero artificial center-pulling or outward creep
/// - True 3D convex die-to-die collisions with spin transfer, anti-stacking slide-off, and settled body sleep
/// - Underdamped harmonic spring pudding wobble for `.gummy`
public enum MultiBodyDiceSimulator {
    /// Froude-scaled effective gravity matching real hefty tabletop dice tossed into a tray (weighty, readable 3D tumble).
    public static let effectiveGravity: Float = 13.5

    private struct BodyState {
        var p: SIMD3<Float>
        var q: simd_quatf
        var v: SIMD3<Float>
        var w: SIMD3<Float>
        var launchAlpha: SIMD3<Float>
        var launchWindow: ClosedRange<Double>
        var squashDisp: Float = 0
        var squashVel: Float = 0
        var settledCounter: Int = 0
        var rimWedgeCounter: Int = 0
        var isSettled: Bool = false
        var settledTime: Double = 0
        var lastFlutterTime: Double = -1.0
        var worldVerts: [SIMD3<Float>]
        var minVertY: Float = 0
        var supportOffset: Float = 0
        var rot: simd_float3x3 = matrix_identity_float3x3
        var invInertiaWorld: simd_float3x3 = matrix_identity_float3x3
        var inertiaWorld: simd_float3x3 = matrix_identity_float3x3
    }

    public static func simulate(
        initialStates: [BodyInitialState],
        geometry: DieGeometry,
        material: DiceMaterialKind,
        bowl: BowlGeometry = .standard,
        maxDuration: Double = 4.2
    ) -> MultiBodySimulationResult {
        guard !initialStates.isEmpty else {
            return MultiBodySimulationResult(
                keyframes: [],
                impacts: [],
                duration: 0,
                settledFaces: [],
                settledTimes: [],
                finalPositions: [],
                finalOrientations: []
            )
        }

        // 240Hz physics substep (records keyframes every 2 substeps = 120Hz) for crisp high-spin D4/coin/D20 fidelity
        let dt: Float = 1.0 / 240.0
        let gravity: Float = effectiveGravity
        let matProf = MaterialPhysicsProfile.profile(for: material)
        let shapeProf = ShapePhysicsProfile.profile(for: geometry.kind)

        let restitution = min(0.72, max(0.10, matProf.restitution * shapeProf.restitutionMultiplier))
        let wallRestitution = min(0.75, max(0.16, matProf.wallRestitution * shapeProf.restitutionMultiplier))
        let dieRestitution = min(0.72, max(0.16, matProf.dieRestitution * shapeProf.restitutionMultiplier))
        let friction = matProf.friction

        let mass: Float = matProf.massScale
        let invMass: Float = 1.0 / mass

        // Exact local principal inertia diagonal `I_local` and `I_local^-1`
        let isAnisotropicCoin = (geometry.kind == .coin)
        let localInertiaDiag: SIMD3<Float>
        let localInvInertiaDiag: SIMD3<Float>
        if isAnisotropicCoin {
            let r = 0.6 * geometry.size
            let h = 0.14 * geometry.size
            let iy = 0.5 * mass * r * r
            let ixz = mass * (0.25 * r * r + (1.0 / 12.0) * h * h)
            localInertiaDiag = SIMD3<Float>(ixz, iy, ixz)
            localInvInertiaDiag = SIMD3<Float>(1.0 / ixz, 1.0 / iy, 1.0 / ixz)
        } else {
            let invI = geometry.invInertia / mass
            let iVal = 1.0 / invI
            localInertiaDiag = SIMD3<Float>(repeating: iVal)
            localInvInertiaDiag = SIMD3<Float>(repeating: invI)
        }

        let cornerRadius = geometry.roundingRadius
        let isCube = geometry.kind.isCube
        let coreHalf = max(0.001, geometry.size * 0.5 - cornerRadius)

        // Underdamped spring constants for gummy pudding wobble (~5.8 Hz, ~0.24s visible quiver)
        let jellyOmega: Float = 36.0
        let jellyZeta: Float = 0.24

        let count = initialStates.count
        var bodies: [BodyState] = initialStates.map { initState in
            let q = simd_normalize(initState.orientation)
            var p = initState.position
            let rho = hypot(p.x, p.z)
            let maxInitR = max(0.005, bowl.innerRimRadius - geometry.boundingRadius * 0.94)
            if rho > maxInitR && rho > 1e-5 {
                let s = maxInitR / rho
                p.x *= s
                p.z *= s
            }
            let floorY = bowl.floorHeight(atRadius: hypot(p.x, p.z))
            let initSupport = floorY + geometry.supportHeight(orientation: q)
            if p.y < initSupport { p.y = initSupport }
            return BodyState(
                p: p,
                q: q,
                v: initState.linearVelocity,
                w: initState.angularVelocity,
                launchAlpha: initState.launchAngularAccel,
                launchWindow: initState.launchAccelWindow,
                worldVerts: Array(repeating: .zero, count: geometry.coreVertices.count)
            )
        }

        // Separate any accidental initial overlap before step 1
        for _ in 0..<4 {
            for i in 0..<count {
                for j in (i + 1)..<count {
                    let delta = bodies[j].p - bodies[i].p
                    let horiz = SIMD2<Float>(delta.x, delta.z)
                    let dist = simd_length(horiz)
                    let minDist = geometry.boundingRadius * 1.96
                    if dist < minDist {
                        let dir: SIMD2<Float> = dist > 1e-5 ? (horiz / dist) : SIMD2<Float>(1, 0)
                        let push = (minDist - dist) * 0.52
                        bodies[i].p.x -= dir.x * push
                        bodies[i].p.z -= dir.y * push
                        bodies[j].p.x += dir.x * push
                        bodies[j].p.z += dir.y * push
                    }
                }
            }
        }

        @inline(__always)
        func refreshKinematics(_ b: inout BodyState) {
            b.rot = simd_float3x3(b.q)
            if isAnisotropicCoin {
                let rt = b.rot.transpose
                b.invInertiaWorld = b.rot * simd_float3x3(diagonal: localInvInertiaDiag) * rt
                b.inertiaWorld = b.rot * simd_float3x3(diagonal: localInertiaDiag) * rt
            } else {
                b.invInertiaWorld = simd_float3x3(diagonal: localInvInertiaDiag)
                b.inertiaWorld = simd_float3x3(diagonal: localInertiaDiag)
            }
            if isCube {
                let rx = b.rot.columns.0 * coreHalf
                let ry = b.rot.columns.1 * coreHalf
                let rz = b.rot.columns.2 * coreHalf
                b.worldVerts[0] = -rx - ry - rz
                b.worldVerts[1] = -rx - ry + rz
                b.worldVerts[2] = -rx + ry - rz
                b.worldVerts[3] = -rx + ry + rz
                b.worldVerts[4] =  rx - ry - rz
                b.worldVerts[5] =  rx - ry + rz
                b.worldVerts[6] =  rx + ry - rz
                b.worldVerts[7] =  rx + ry + rz
                b.supportOffset = abs(rx.y) + abs(ry.y) + abs(rz.y)
                b.minVertY = -b.supportOffset
            } else {
                var minY: Float = .greatestFiniteMagnitude
                for k in 0..<geometry.coreVertices.count {
                    let d = b.rot * geometry.coreVertices[k]
                    b.worldVerts[k] = d
                    if d.y < minY { minY = d.y }
                }
                b.minVertY = minY
                b.supportOffset = -minY
            }
        }

        @inline(__always)
        func makePose(_ b: BodyState, phase: String) -> DicePose {
            let floorY = bowl.floorHeight(atRadius: hypot(b.p.x, b.p.z))
            let support = floorY + b.supportOffset + cornerRadius
            let scale: SIMD3<Float>
            if matProf.hasJellyWobble && abs(b.squashDisp) > 1e-4 {
                let sy = min(max(1.0 + b.squashDisp, 0.78), 1.16)
                let sxz = 1.0 / sqrt(sy)
                scale = SIMD3<Float>(sxz, sy, sxz)
            } else {
                scale = SIMD3<Float>(repeating: 1)
            }
            return DicePose(
                positionXZ: SIMD2<Float>(b.p.x, b.p.z),
                elevationY: max(b.p.y, support),
                orientation: b.q,
                scale: scale,
                lowestPointY: max(0, b.p.y - support),
                phase: phase
            )
        }

        for i in 0..<count {
            refreshKinematics(&bodies[i])
        }

        let maxSteps = Int(maxDuration / Double(dt))
        var keyframes: [MultiBodyKeyframe] = []
        keyframes.reserveCapacity(min(maxSteps / 2 + 4, 520))
        keyframes.append(MultiBodyKeyframe(
            time: 0,
            poses: bodies.map { makePose($0, phase: "launch") }
        ))

        var impacts: [MultiBodyImpact] = []
        impacts.reserveCapacity(48)

        var lastFloorSoundTime = Array(repeating: -1.0, count: count)
        var lastRimSoundTime = Array(repeating: -1.0, count: count)
        var lastDieSoundTime: Double = -1.0
        var currentTime: Double = 0

        // Pre-allocated per-contact PGS storage to avoid heap churn inside 240Hz loop
        let vertCount = geometry.coreVertices.count
        var floorAccN = Array(repeating: Array(repeating: Float(0), count: vertCount), count: count)
        var floorAccTX = Array(repeating: Array(repeating: Float(0), count: vertCount), count: count)
        var floorAccTZ = Array(repeating: Array(repeating: Float(0), count: vertCount), count: count)
        var floorTargetVn = Array(repeating: Array(repeating: Float(0), count: vertCount), count: count)
        var floorPen = Array(repeating: Array(repeating: Float(0), count: vertCount), count: count)
        var floorActive = Array(repeating: [Int](), count: count)
        var rimPen = Array(repeating: Float(0), count: vertCount)
        var rimActive: [Int] = []
        rimActive.reserveCapacity(vertCount)

        let linAirDecay = exp(-matProf.linearDamping * dt)
        let angAirDecay = exp(-matProf.angularDamping * dt)

        for stepIdx in 1...maxSteps {
            currentTime = Double(stepIdx) * Double(dt)

            // 1. Symplectic Euler integration: pure vertical gravity + exact Euler gyroscopic torque for coins
            for i in 0..<count {
                if bodies[i].isSettled {
                    bodies[i].v = .zero
                    bodies[i].w = .zero
                    continue
                }

                bodies[i].v.y -= gravity * dt

                // Causal fingertip-release angular acceleration during per-throw lift-off window
                if bodies[i].launchWindow.contains(currentTime) {
                    bodies[i].w += bodies[i].launchAlpha * dt
                }

                // Exact gyroscopic precession `-ω × (I ω)` for anisotropic coin (creates authentic Euler's disk wobble!)
                if isAnisotropicCoin {
                    let L = bodies[i].inertiaWorld * bodies[i].w
                    let gyroTorque = -simd_cross(bodies[i].w, L)
                    bodies[i].w += (bodies[i].invInertiaWorld * gyroTorque) * dt
                }

                // Subtle air drag
                bodies[i].v *= linAirDecay
                bodies[i].w *= angAirDecay

                bodies[i].p += bodies[i].v * dt
                let wMag = simd_length(bodies[i].w)
                if wMag > 1e-5 {
                    let dq = simd_quatf(angle: wMag * dt, axis: bodies[i].w / wMag)
                    bodies[i].q = simd_normalize(dq * bodies[i].q)
                }
                refreshKinematics(&bodies[i])
            }

            var stepFloorClosing = Array(repeating: Float(0), count: count)
            var stepRimClosing = Array(repeating: Float(0), count: count)
            var stepRimAzimuth = Array(repeating: Float(0), count: count)
            var stepTouching = Array(repeating: false, count: count)
            var stepDieClosing: Float = 0
            var stepDieBodyIndex: Int = 0

            // Build active floor contact manifolds per body before PGS iterations
            for i in 0..<count {
                floorActive[i].removeAll(keepingCapacity: true)
                if bodies[i].isSettled {
                    stepTouching[i] = true
                    continue
                }
                // During the first ~16ms of active upward launch, prevent flat-resting coins/dice from
                // stubbing their downward-swinging rim into the floor before clearing the tray surface.
                if stepIdx <= 4 && bodies[i].v.y > 0.5 {
                    continue
                }
                let floorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                let lowest = bodies[i].p.y - (bodies[i].supportOffset + cornerRadius)
                if lowest <= floorY + 0.0005 {
                    stepTouching[i] = true
                    let reverseCollect = ((stepIdx + i) & 1) == 1
                    for rawIdx in 0..<vertCount {
                        let k = reverseCollect ? (vertCount - 1 - rawIdx) : rawIdx
                        let d = bodies[i].worldVerts[k]
                        let pen = (floorY + cornerRadius) - (bodies[i].p.y + d.y)
                        if pen > -0.0004 {
                            floorActive[i].append(k)
                            floorPen[i][k] = pen
                            floorAccN[i][k] = 0
                            floorAccTX[i][k] = 0
                            floorAccTZ[i][k] = 0
                            let arm = SIMD3<Float>(d.x, d.y - cornerRadius, d.z)
                            let vn0 = (bodies[i].v + simd_cross(bodies[i].w, arm)).y
                            if stepIdx > 3 && -vn0 > stepFloorClosing[i] {
                                stepFloorClosing[i] = -vn0
                            }
                            // Restitution velocity slop: preserve crisp 3rd/4th micro-bounces down to 0.16 m/s, then plant inelastic
                            let eEff: Float = (vn0 < -0.16 && stepIdx > 3) ? restitution : 0.0
                            floorTargetVn[i][k] = -eEff * min(0, vn0)
                        }
                    }
                    // Sort active contacts by descending penetration depth (deepest contact first).
                    // Because penetration depth is invariant under the die's symmetry group and exact ties
                    // alternate direction by `(stepIdx + i) & 1`, this eliminates vertex-index ordering bias
                    // (e.g. coin +Y rim being solved before -Y rim on edge-on impacts).
                    let activeCount = floorActive[i].count
                    if activeCount > 1 {
                        for m in 1..<activeCount {
                            let key = floorActive[i][m]
                            let keyPen = floorPen[i][key]
                            var n = m - 1
                            while n >= 0 && floorPen[i][floorActive[i][n]] < keyPen - 1e-6 {
                                floorActive[i][n + 1] = floorActive[i][n]
                                n -= 1
                            }
                            floorActive[i][n + 1] = key
                        }
                    }
                }
            }

            // 2. Symmetric Projected Gauss-Seidel (SPGS) Sequential Impulse Solver (6 iterations at 240Hz)
            for iter in 0..<6 {
                let reverseSweep = (iter & 1) == 1
                // 2a. Per-Vertex Floor Manifold (EXACT r × N = (-r.z, 0, +r.x) Newtonian torque + accumulated friction cone)
                for i in 0..<count {
                    guard !bodies[i].isSettled else { continue }
                    let active = floorActive[i]
                    if !active.isEmpty {
                        let invI = bodies[i].invInertiaWorld
                        let activeCount = active.count
                        for idx in 0..<activeCount {
                            let k = reverseSweep ? active[activeCount - 1 - idx] : active[idx]
                            let d = bodies[i].worldVerts[k]
                            let arm = SIMD3<Float>(d.x, d.y - cornerRadius, d.z)

                            // Normal impulse along +Y: r × (0, 1, 0) = (-arm.z, 0, +arm.x)
                            let vc = bodies[i].v + simd_cross(bodies[i].w, arm)
                            let rCrossN = SIMD3<Float>(-arm.z, 0, arm.x)
                            let invIRCrossN = invI * rCrossN
                            let kn = invMass + simd_dot(rCrossN, invIRCrossN)
                            let dJn = (floorTargetVn[i][k] - vc.y) / max(kn, 1e-6)
                            let oldJn = floorAccN[i][k]
                            let newJn = max(0, oldJn + dJn)
                            let appliedJn = newJn - oldJn
                            floorAccN[i][k] = newJn

                            if appliedJn != 0 {
                                bodies[i].v.y += appliedJn * invMass
                                bodies[i].w += invIRCrossN * appliedJn
                            }

                            // Tangential Coulomb friction along X and Z, clamped to circular cone `sqrt(jx^2 + jz^2) <= μ * jn`
                            let vcAfterN = bodies[i].v + simd_cross(bodies[i].w, arm)
                            // X tangent: r × (1, 0, 0) = (0, arm.z, -arm.y)
                            let rCrossX = SIMD3<Float>(0, arm.z, -arm.y)
                            let invIRCrossX = invI * rCrossX
                            let kx = invMass + simd_dot(rCrossX, invIRCrossX)
                            // Z tangent: r × (0, 0, 1) = (arm.y, -arm.x, 0)
                            let rCrossZ = SIMD3<Float>(arm.y, -arm.x, 0)
                            let invIRCrossZ = invI * rCrossZ
                            let kz = invMass + simd_dot(rCrossZ, invIRCrossZ)

                            let dJx = -vcAfterN.x / max(kx, 1e-6)
                            let dJz = -vcAfterN.z / max(kz, 1e-6)
                            let oldJx = floorAccTX[i][k]
                            let oldJz = floorAccTZ[i][k]
                            var newJx = oldJx + dJx
                            var newJz = oldJz + dJz
                            let maxFriction = friction * newJn
                            let mag = hypot(newJx, newJz)
                            if mag > maxFriction && mag > 1e-7 {
                                let s = maxFriction / mag
                                newJx *= s
                                newJz *= s
                            }
                            let appliedJx = newJx - oldJx
                            let appliedJz = newJz - oldJz
                            floorAccTX[i][k] = newJx
                            floorAccTZ[i][k] = newJz

                            if appliedJx != 0 {
                                bodies[i].v.x += appliedJx * invMass
                                bodies[i].w += invIRCrossX * appliedJx
                            }
                            if appliedJz != 0 {
                                bodies[i].v.z += appliedJz * invMass
                                bodies[i].w += invIRCrossZ * appliedJz
                            }
                        }
                    }

                    // 2b. Raised Bowl Inner Rim Wall (per-vertex impulse ordered symmetrically by penetration depth)
                    let rhoCenter = hypot(bodies[i].p.x, bodies[i].p.z)
                    if rhoCenter + geometry.boundingRadius > bowl.innerRimRadius - 0.001 {
                        let invI = bodies[i].invInertiaWorld
                        rimActive.removeAll(keepingCapacity: true)
                        let reverseRimCollect = ((stepIdx + iter + i) & 1) == 1
                        for rawIdx in 0..<vertCount {
                            let k = reverseRimCollect ? (vertCount - 1 - rawIdx) : rawIdx
                            let d = bodies[i].worldVerts[k]
                            let wx = bodies[i].p.x + d.x
                            let wz = bodies[i].p.z + d.z
                            let rho = hypot(wx, wz)
                            let penW = (rho + cornerRadius) - bowl.innerRimRadius
                            if penW > 0 && rho > 1e-5 {
                                rimActive.append(k)
                                rimPen[k] = penW
                            }
                        }
                        if rimActive.count > 1 {
                            for m in 1..<rimActive.count {
                                let key = rimActive[m]
                                let keyPen = rimPen[key]
                                var n = m - 1
                                while n >= 0 && rimPen[rimActive[n]] < keyPen - 1e-6 {
                                    rimActive[n + 1] = rimActive[n]
                                    n -= 1
                                }
                                rimActive[n + 1] = key
                            }
                        }
                        for k in rimActive {
                            let d = bodies[i].worldVerts[k]
                            let wx = bodies[i].p.x + d.x
                            let wz = bodies[i].p.z + d.z
                            let rho = hypot(wx, wz)
                            let normal = SIMD3<Float>(-wx / rho, 0, -wz / rho)
                            let arm = d - cornerRadius * normal
                            let vc = bodies[i].v + simd_cross(bodies[i].w, arm)
                            let vn = simd_dot(vc, normal)
                            if iter == 0 && -vn > stepRimClosing[i] {
                                stepRimClosing[i] = -vn
                                stepRimAzimuth[i] = atan2(wz, wx)
                            }
                            if vn < -0.02 {
                                let rCrossN = simd_cross(arm, normal)
                                let invIRCrossN = invI * rCrossN
                                let kn = invMass + simd_dot(rCrossN, invIRCrossN)
                                let eWall: Float = (vn < -0.22) ? wallRestitution : 0.0
                                let jn = max(0, (-(1.0 + eWall) * vn) / max(kn, 1e-6))
                                if jn > 0 {
                                    bodies[i].v += (jn * invMass) * normal
                                    bodies[i].w += invIRCrossN * jn
                                    let vc2 = bodies[i].v + simd_cross(bodies[i].w, arm)
                                    let vt = vc2 - simd_dot(vc2, normal) * normal
                                    let st = simd_length(vt)
                                    if st > 1e-5 {
                                        let tDir = vt / st
                                        let rCrossT = simd_cross(arm, tDir)
                                        let invIRCrossT = invI * rCrossT
                                        let kt = invMass + simd_dot(rCrossT, invIRCrossT)
                                        let jt = min(friction * 0.70 * jn, st / max(kt, 1e-6))
                                        bodies[i].v -= (jt * invMass) * tDir
                                        bodies[i].w -= invIRCrossT * jt
                                    }
                                }
                            }
                        }
                    }
                }

                // 2c. True 3D Convex Die-to-Die Collision Solver
                if count > 1 {
                    for i in 0..<count {
                        for j in (i + 1)..<count {
                            if bodies[i].isSettled && bodies[j].isSettled { continue }
                            let diff = bodies[j].p - bodies[i].p
                            let distSq = simd_length_squared(diff)
                            let broadLimit = geometry.boundingRadius * 2.05
                            guard distSq < broadLimit * broadLimit else { continue }

                            let dist = sqrt(distSq)
                            let normal: SIMD3<Float> = dist > 1e-5 ? (diff / dist) : SIMD3<Float>(1, 0, 0)

                            var maxI: Float = -.greatestFiniteMagnitude
                            for d in bodies[i].worldVerts {
                                let proj = simd_dot(d, normal)
                                if proj > maxI { maxI = proj }
                            }
                            var maxJ: Float = -.greatestFiniteMagnitude
                            for d in bodies[j].worldVerts {
                                let proj = -simd_dot(d, normal)
                                if proj > maxJ { maxJ = proj }
                            }

                            let pen = (maxI + maxJ + 2.0 * cornerRadius) - dist
                            guard pen > 0 else { continue }

                            var sumI = SIMD3<Float>.zero
                            var cntI: Float = 0
                            for d in bodies[i].worldVerts where maxI - simd_dot(d, normal) < 0.0025 {
                                sumI += d + normal * cornerRadius
                                cntI += 1
                            }
                            let armI = cntI > 0 ? (sumI / cntI) : (normal * (maxI + cornerRadius))

                            var sumJ = SIMD3<Float>.zero
                            var cntJ: Float = 0
                            for d in bodies[j].worldVerts where maxJ + simd_dot(d, normal) < 0.0025 {
                                sumJ += d - normal * cornerRadius
                                cntJ += 1
                            }
                            let armJ = cntJ > 0 ? (sumJ / cntJ) : (-normal * (maxJ + cornerRadius))

                            let vi = bodies[i].v + simd_cross(bodies[i].w, armI)
                            let vj = bodies[j].v + simd_cross(bodies[j].w, armJ)
                            let vRel = vj - vi
                            let vn = simd_dot(vRel, normal)

                            if iter == 0 && -vn > stepDieClosing {
                                stepDieClosing = -vn
                                stepDieBodyIndex = i
                            }

                            if vn < -0.025 {
                                let rICrossN = simd_cross(armI, normal)
                                let rJCrossN = simd_cross(armJ, normal)
                                let invIRIN = bodies[i].invInertiaWorld * rICrossN
                                let invJRJN = bodies[j].invInertiaWorld * rJCrossN
                                let kn = 2.0 * invMass + simd_dot(rICrossN, invIRIN) + simd_dot(rJCrossN, invJRJN)
                                let eDie: Float = (vn < -0.18) ? dieRestitution : 0.0
                                let jn = max(0, (-(1.0 + eDie) * vn) / max(kn, 1e-6))

                                if jn > 0 {
                                    if -vn > 0.06 {
                                        bodies[i].isSettled = false
                                        bodies[i].settledCounter = 0
                                        bodies[j].isSettled = false
                                        bodies[j].settledCounter = 0
                                    }

                                    bodies[i].v -= (jn * invMass) * normal
                                    bodies[j].v += (jn * invMass) * normal
                                    bodies[i].w -= invIRIN * jn
                                    bodies[j].w += invJRJN * jn

                                    let vt = vRel - vn * normal
                                    let st = simd_length(vt)
                                    if st > 1e-5 {
                                        let tDir = vt / st
                                        let rICrossT = simd_cross(armI, tDir)
                                        let rJCrossT = simd_cross(armJ, tDir)
                                        let invIRIT = bodies[i].invInertiaWorld * rICrossT
                                        let invJRJT = bodies[j].invInertiaWorld * rJCrossT
                                        let kt = 2.0 * invMass + simd_dot(rICrossT, invIRIT) + simd_dot(rJCrossT, invJRJT)
                                        let jt = min(friction * 0.78 * jn, st / max(kt, 1e-6))
                                        bodies[i].v += (jt * invMass) * tDir
                                        bodies[j].v -= (jt * invMass) * tDir
                                        bodies[i].w += invIRIT * jt
                                        bodies[j].w -= invJRJT * jt
                                    }
                                }
                            }

                            // Pure positional separation on final iteration (zero phantom drift velocity)
                            if iter == 5 && pen > 0.0003 {
                                let corr = (pen - 0.00015) * 0.50
                                if bodies[i].isSettled && !bodies[j].isSettled {
                                    bodies[j].p += normal * (corr * 2.0)
                                } else if bodies[j].isSettled && !bodies[i].isSettled {
                                    bodies[i].p -= normal * (corr * 2.0)
                                } else {
                                    bodies[i].p -= normal * corr
                                    bodies[j].p += normal * corr
                                }
                            }

                            // Anti-stacking: if die rests directly atop another die, let gravity slide it cleanly off
                            if iter == 0 && abs(normal.y) > 0.48 {
                                let upperIdx = bodies[j].p.y >= bodies[i].p.y ? j : i
                                let lowerIdx = upperIdx == j ? i : j
                                let hDelta = SIMD2<Float>(
                                    bodies[upperIdx].p.x - bodies[lowerIdx].p.x,
                                    bodies[upperIdx].p.z - bodies[lowerIdx].p.z
                                )
                                let hLen = simd_length(hDelta)
                                let slideDir: SIMD2<Float>
                                if hLen > 0.002 {
                                    slideDir = hDelta / hLen
                                } else {
                                    let toCenter = SIMD2<Float>(-bodies[upperIdx].p.x, -bodies[upperIdx].p.z)
                                    let cLen = simd_length(toCenter)
                                    slideDir = cLen > 1e-4 ? (toCenter / cLen) : SIMD2<Float>(1, 0)
                                }
                                bodies[upperIdx].v.x += slideDir.x * (6.0 * dt)
                                bodies[upperIdx].v.z += slideDir.y * (6.0 * dt)
                                bodies[upperIdx].w += SIMD3<Float>(slideDir.y, 0, -slideDir.x) * (16.0 * dt)
                            }
                        }
                    }
                }
            }

            // 3. Geometric floor & rim positional projection, coin flutter detection, jelly spring, and clean rest sleep
            var allSettled = true
            for i in 0..<count {
                if bodies[i].isSettled {
                    if matProf.hasJellyWobble && (abs(bodies[i].squashDisp) > 1e-4 || abs(bodies[i].squashVel) > 1e-3) {
                        let springAccel = -(jellyOmega * jellyOmega) * bodies[i].squashDisp
                            - (2.0 * jellyZeta * jellyOmega) * bodies[i].squashVel
                        bodies[i].squashVel += springAccel * dt
                        bodies[i].squashDisp += bodies[i].squashVel * dt
                        bodies[i].squashDisp = min(max(bodies[i].squashDisp, -0.22), 0.16)
                        if abs(bodies[i].squashDisp) >= 0.006 || abs(bodies[i].squashVel) >= 0.10 {
                            allSettled = false
                        }
                    }
                    continue
                }

                // Pure geometric inner-rim projection so no vertex exits the physical wall
                var maxVertexRho: Float = 0
                for d in bodies[i].worldVerts {
                    let r = hypot(bodies[i].p.x + d.x, bodies[i].p.z + d.z) + cornerRadius
                    if r > maxVertexRho { maxVertexRho = r }
                }
                if maxVertexRho > bowl.innerRimRadius {
                    let excess = maxVertexRho - bowl.innerRimRadius
                    let cRho = hypot(bodies[i].p.x, bodies[i].p.z)
                    if cRho > 1e-5 {
                        let nx = -bodies[i].p.x / cRho
                        let nz = -bodies[i].p.z / cRho
                        bodies[i].p.x += nx * excess
                        bodies[i].p.z += nz * excess
                        let vOut = -(bodies[i].v.x * nx + bodies[i].v.z * nz)
                        if vOut > 0 {
                            bodies[i].v.x += vOut * nx
                            bodies[i].v.z += vOut * nz
                        }
                    }
                }

                // Pure geometric floor projection (zero vertical penetration, zero artificial upward bounce)
                let floorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                let supportY = floorY + bodies[i].supportOffset + cornerRadius
                if bodies[i].p.y < supportY {
                    if !(stepIdx <= 4 && bodies[i].v.y > 0.5) {
                        stepTouching[i] = true
                    }
                    bodies[i].p.y = supportY
                    if bodies[i].v.y < 0 { bodies[i].v.y = 0 }
                }

                let faceCheck = geometry.restingValue(orientation: bodies[i].q)
                let linSpeed = simd_length(bodies[i].v)
                let angSpeed = simd_length(bodies[i].w)

                // Coin Euler's disk micro-click audio events during natural gyroscopic rim-wobble settle
                if shapeProf.eulerCoinFlutter
                    && stepTouching[i]
                    && faceCheck.alignment > 0.91
                    && faceCheck.alignment < 0.997
                    && abs(bodies[i].v.y) < 0.16
                    && angSpeed > 1.0 {
                    let tilt = acos(min(1.0, max(-1.0, faceCheck.alignment)))
                    let tiltFrac = min(1.0, max(0.0, tilt / 0.36))
                    let interval = 0.028 + Double(tiltFrac) * 0.045
                    if currentTime - bodies[i].lastFlutterTime >= interval {
                        bodies[i].lastFlutterTime = currentTime
                        impacts.append(MultiBodyImpact(
                            time: currentTime,
                            kind: .coinFlutter,
                            intensity: min(0.55, max(0.14, 0.16 + tiltFrac * 0.36)),
                            azimuth: nil,
                            bodyIndex: i
                        ))
                    }
                }

                // Subtle real rolling resistance (per-vertex PGS Coulomb friction already handles sliding & torsional braking!)
                if stepTouching[i] {
                    let rollDamp: Float = (geometry.kind == .d20 || geometry.kind == .d12) ? 0.9992 : 0.9985
                    bodies[i].v.x *= rollDamp
                    bodies[i].v.z *= rollDamp
                    bodies[i].w *= (shapeProf.eulerCoinFlutter ? 0.9974 : 0.9984)
                }

                // Only un-wedge if genuinely pinched AGAINST THE OUTER RIM wall at >15° tilt for >0.25s (NEVER in open tray!)
                let rhoNow = hypot(bodies[i].p.x, bodies[i].p.z)
                if stepTouching[i]
                    && rhoNow > bowl.innerRimRadius - geometry.boundingRadius * 1.08
                    && linSpeed < 0.04
                    && angSpeed < 0.9
                    && faceCheck.alignment < 0.965 {
                    bodies[i].rimWedgeCounter += 1
                    if bodies[i].rimWedgeCounter >= 60 {
                        bodies[i].rimWedgeCounter = 0
                        let invR = 1.0 / max(rhoNow, 1e-4)
                        bodies[i].v.x += (-bodies[i].p.x * invR) * 0.10
                        bodies[i].v.z += (-bodies[i].p.z * invR) * 0.10
                    }
                } else {
                    bodies[i].rimWedgeCounter = 0
                }

                // Underdamped gummy jelly spring excited by real closing impacts
                if matProf.hasJellyWobble {
                    let hitEnergy = max(stepFloorClosing[i], max(stepRimClosing[i] * 0.85, (stepDieBodyIndex == i ? stepDieClosing * 0.75 : 0)))
                    if hitEnergy > 0.22 {
                        bodies[i].squashVel -= min(5.0, hitEnergy * 2.8)
                    }
                    let springAccel = -(jellyOmega * jellyOmega) * bodies[i].squashDisp
                        - (2.0 * jellyZeta * jellyOmega) * bodies[i].squashVel
                    bodies[i].squashVel += springAccel * dt
                    bodies[i].squashDisp += bodies[i].squashVel * dt
                    bodies[i].squashDisp = min(max(bodies[i].squashDisp, -0.22), 0.16)
                }

                // Impulse-scaled audio/haptic events (normalized for g=24 m/s² impact speeds)
                if stepFloorClosing[i] > 0.22 && (currentTime - lastFloorSoundTime[i]) > 0.052 {
                    lastFloorSoundTime[i] = currentTime
                    let intensity = min(1.0, max(0.16, stepFloorClosing[i] / 1.85))
                    impacts.append(MultiBodyImpact(
                        time: currentTime,
                        kind: .floor,
                        intensity: intensity,
                        azimuth: nil,
                        bodyIndex: i
                    ))
                }
                if stepRimClosing[i] > 0.20 && (currentTime - lastRimSoundTime[i]) > 0.058 {
                    lastRimSoundTime[i] = currentTime
                    let intensity = min(1.0, max(0.18, stepRimClosing[i] / 1.60))
                    impacts.append(MultiBodyImpact(
                        time: currentTime,
                        kind: .rim,
                        intensity: intensity,
                        azimuth: stepRimAzimuth[i],
                        bodyIndex: i
                    ))
                }

                // Crisp natural sleep lock when flat & still
                let jellyQuiet = !matProf.hasJellyWobble
                    || (abs(bodies[i].squashDisp) < 0.008 && abs(bodies[i].squashVel) < 0.12)

                if stepTouching[i] && linSpeed < 0.025 && angSpeed < 0.55 && faceCheck.alignment > 0.996 {
                    bodies[i].settledCounter += 1
                    if bodies[i].settledCounter >= 8 && !bodies[i].isSettled {
                        let flatQ = alignFlatPreservingYaw(orientation: bodies[i].q, value: faceCheck.value, geometry: geometry)
                        let restFloorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                        bodies[i].q = flatQ
                        bodies[i].p.y = restFloorY + geometry.supportHeight(orientation: flatQ)
                        bodies[i].v = .zero
                        bodies[i].w = .zero
                        refreshKinematics(&bodies[i])
                        bodies[i].isSettled = true
                        bodies[i].settledTime = currentTime
                    }
                } else {
                    bodies[i].settledCounter = 0
                }

                if !bodies[i].isSettled || !jellyQuiet {
                    allSettled = false
                }
            }

            if stepDieClosing > 0.16 && (currentTime - lastDieSoundTime) > 0.042 {
                lastDieSoundTime = currentTime
                let intensity = min(1.0, max(0.18, stepDieClosing / 1.45))
                impacts.append(MultiBodyImpact(
                    time: currentTime,
                    kind: .dieCollision,
                    intensity: intensity,
                    azimuth: nil,
                    bodyIndex: stepDieBodyIndex
                ))
            }

            // Record at 120Hz (every 2 substeps)
            if stepIdx.isMultiple(of: 2) || allSettled {
                let phase = currentTime < 0.14 ? "launch" : "tumble"
                keyframes.append(MultiBodyKeyframe(
                    time: currentTime,
                    poses: bodies.map { makePose($0, phase: phase) }
                ))
            }

            if allSettled && stepIdx > 24 {
                break
            }
        }

        var settledFaces: [Int] = []
        var settledTimes: [Double] = []
        var finalPositions: [SIMD3<Float>] = []
        var finalOrientations: [simd_quatf] = []
        var finalPoses: [DicePose] = []
        let finalTime = currentTime + 0.02

        for i in 0..<count {
            let landed = geometry.restingValue(orientation: bodies[i].q)
            let flatQ = alignFlatPreservingYaw(orientation: bodies[i].q, value: landed.value, geometry: geometry)
            let floorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
            let flatSupport = floorY + geometry.supportHeight(orientation: flatQ)
            let flatPos = SIMD3<Float>(bodies[i].p.x, flatSupport, bodies[i].p.z)

            settledFaces.append(landed.value)
            settledTimes.append(bodies[i].isSettled ? bodies[i].settledTime : finalTime)
            finalPositions.append(flatPos)
            finalOrientations.append(flatQ)
            finalPoses.append(DicePose(
                positionXZ: SIMD2<Float>(flatPos.x, flatPos.z),
                elevationY: flatSupport,
                orientation: flatQ,
                scale: SIMD3<Float>(repeating: 1),
                lowestPointY: 0,
                phase: "settled"
            ))
        }

        keyframes.append(MultiBodyKeyframe(time: finalTime, poses: finalPoses))

        return MultiBodySimulationResult(
            keyframes: keyframes,
            impacts: impacts,
            duration: finalTime,
            settledFaces: settledFaces,
            settledTimes: settledTimes,
            finalPositions: finalPositions,
            finalOrientations: finalOrientations
        )
    }

    private static func alignFlatPreservingYaw(orientation q: simd_quatf, value: Int, geometry: DieGeometry) -> simd_quatf {
        let baseQ = geometry.restingOrientation(value: value)
        let delta = q * baseQ.inverse
        let yaw = 2.0 * atan2(delta.imag.y, delta.real)
        return simd_normalize(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * baseQ)
    }
}
