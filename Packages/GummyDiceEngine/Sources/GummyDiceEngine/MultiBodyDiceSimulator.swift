import Foundation
import simd

/// Initial state for one die inside the shared multi-body bowl simulation.
public struct BodyInitialState: Sendable {
    public var position: SIMD3<Float>
    public var orientation: simd_quatf
    public var linearVelocity: SIMD3<Float>
    public var angularVelocity: SIMD3<Float>

    public init(
        position: SIMD3<Float>,
        orientation: simd_quatf,
        linearVelocity: SIMD3<Float>,
        angularVelocity: SIMD3<Float>
    ) {
        self.position = position
        self.orientation = orientation
        self.linearVelocity = linearVelocity
        self.angularVelocity = angularVelocity
    }
}

/// Per-die pose snapshot recorded at 120Hz in world bowl coordinates.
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
    /// Impact angle on the circular bowl rim (`atan2(z, x)`), populated for `.rim`.
    public let azimuth: Float?
    /// Index of the primary body (for per-die tracking).
    public let bodyIndex: Int
}

/// Result of one shared-world 120Hz multi-body simulation.
public struct MultiBodySimulationResult: Sendable {
    public let keyframes: [MultiBodyKeyframe]
    public let impacts: [MultiBodyImpact]
    public let duration: Double
    public let settledFaces: [Int]
    public let settledTimes: [Double]
    public let finalPositions: [SIMD3<Float>]
    public let finalOrientations: [simd_quatf]
}

/// 120Hz shared-world multi-body rigid-body simulator supporting:
/// - True die-to-die 3D convex collisions with spin transfer and Coulomb friction (Q2)
/// - Visible shallow bowl concavity and inner-rim wall rebound with impact azimuth (Q3/Q7)
/// - Material & shape dual-layer physics differentiation (Q4)
/// - Coin Euler's disk precessing rim wobble + flutter micro-impacts (Q4/Q10)
/// - Anti-stacking slide-off and anti-wedging rim release (Q9)
/// - Underdamped harmonic spring pudding wobble for `.gummy` (Q11)
public enum MultiBodyDiceSimulator {
    private struct BodyState {
        var p: SIMD3<Float>
        var q: simd_quatf
        var v: SIMD3<Float>
        var w: SIMD3<Float>
        // Underdamped spring oscillator for gummy jelly wobble (scaleY = 1 + disp)
        var squashDisp: Float = 0
        var squashVel: Float = 0
        var settledCounter: Int = 0
        var wedgedCounter: Int = 0
        var isSettled: Bool = false
        var settledTime: Double = 0
        var lastFlutterTime: Double = -1.0
        var worldVerts: [SIMD3<Float>]
        var minVertY: Float = 0
        var supportOffset: Float = 0
        var rot: simd_float3x3 = matrix_identity_float3x3
    }

    public static func simulate(
        initialStates: [BodyInitialState],
        geometry: DieGeometry,
        material: DiceMaterialKind,
        bowl: BowlGeometry = .standard,
        maxDuration: Double = 4.5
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

        let dt: Float = 1.0 / 120.0
        let gravity: Float = 9.81
        let matProf = MaterialPhysicsProfile.profile(for: material)
        let shapeProf = ShapePhysicsProfile.profile(for: geometry.kind)

        let restitution = min(0.75, max(0.12, matProf.restitution * shapeProf.restitutionMultiplier))
        let wallRestitution = min(0.78, max(0.18, matProf.wallRestitution * shapeProf.restitutionMultiplier))
        let dieRestitution = min(0.75, max(0.18, matProf.dieRestitution * shapeProf.restitutionMultiplier))
        let friction = matProf.friction
        let rollingDrag = min(0.994, max(0.92, matProf.rollingDrag + shapeProf.rollingDragDelta))
        let yawDrag = matProf.yawDrag

        let invMass: Float = 1.0 / matProf.massScale
        let invInertia: Float = geometry.invInertia / matProf.massScale
        let cornerRadius = geometry.roundingRadius
        let isCube = geometry.kind.isCube
        let coreHalf = max(0.001, geometry.size * 0.5 - cornerRadius)

        // Underdamped spring constants for gummy pudding wobble (~5.4 Hz, ~0.25s visible quiver)
        let jellyOmega: Float = 34.0
        let jellyZeta: Float = 0.24

        let count = initialStates.count
        var bodies: [BodyState] = initialStates.map { initState in
            let q = simd_normalize(initState.orientation)
            var p = initState.position
            // Clamp initial XZ safely inside inner bowl rim
            let rho = hypot(p.x, p.z)
            let maxInitR = max(0.005, bowl.innerRimRadius - geometry.boundingRadius * 0.92)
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
                worldVerts: Array(repeating: .zero, count: geometry.coreVertices.count)
            )
        }

        // Resolve any accidental initial overlap before step 1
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
        func refreshWorldVerts(_ b: inout BodyState) {
            b.rot = simd_float3x3(b.q)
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
                let sy = min(max(1.0 + b.squashDisp, 0.76), 1.18)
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
            refreshWorldVerts(&bodies[i])
        }

        let maxSteps = Int(maxDuration / Double(dt))
        var keyframes: [MultiBodyKeyframe] = []
        keyframes.reserveCapacity(min(maxSteps + 4, 600))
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

        for stepIdx in 1...maxSteps {
            currentTime = Double(stepIdx) * Double(dt)

            // 1. Symplectic Euler integration (sleeping/settled bodies remain locked by static friction until struck)
            for i in 0..<count {
                if bodies[i].isSettled {
                    bodies[i].v = .zero
                    bodies[i].w = .zero
                    continue
                }

                bodies[i].v.y -= gravity * dt

                // Concave bowl slope acts only while tumbling/airborne; flat-resting dice are held by static friction (tan 1.5° << μ)
                let floorYNow = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                let nearFloor = bodies[i].p.y <= floorYNow + bodies[i].supportOffset + cornerRadius + 0.0015
                let alignNow = geometry.restingValue(orientation: bodies[i].q).alignment
                if !(nearFloor && alignNow > 0.975) {
                    let slopeAccel = gravity * bowl.radialSlopeFactor
                    bodies[i].v.x -= bodies[i].p.x * slopeAccel * dt
                    bodies[i].v.z -= bodies[i].p.z * slopeAccel * dt
                }

                // Subtle aerodynamic drag
                bodies[i].v *= 0.9992
                bodies[i].w *= 0.9988

                bodies[i].p += bodies[i].v * dt
                let wMag = simd_length(bodies[i].w)
                if wMag > 1e-5 {
                    let dq = simd_quatf(angle: wMag * dt, axis: bodies[i].w / wMag)
                    bodies[i].q = simd_normalize(dq * bodies[i].q)
                }
                refreshWorldVerts(&bodies[i])
            }

            // Per-step impact trackers
            var stepFloorClosing = Array(repeating: Float(0), count: count)
            var stepRimClosing = Array(repeating: Float(0), count: count)
            var stepRimAzimuth = Array(repeating: Float(0), count: count)
            var stepTouching = Array(repeating: false, count: count)
            var stepDieClosing: Float = 0
            var stepDieBodyIndex: Int = 0

            // 2. Multi-iteration sequential impulse solver: Floor + Bowl Inner Rim + Die-to-Die
            for iter in 0..<4 {
                // 2a. Floor & Inner Rim for each active body
                for i in 0..<count {
                    if bodies[i].isSettled {
                        stepTouching[i] = true
                        continue
                    }
                    let rhoCenter = hypot(bodies[i].p.x, bodies[i].p.z)
                    let floorY = bowl.floorHeight(atRadius: rhoCenter)

                    // Floor contact manifold (zero resting Baumgarte bias: step 3 enforces exact floor position without micro-hop)
                    if bodies[i].p.y - (floorY + bodies[i].supportOffset + cornerRadius) < 0 {
                        stepTouching[i] = true
                        var contactSum = SIMD3<Float>.zero
                        var cCount: Float = 0
                        for d in bodies[i].worldVerts {
                            let pen = (floorY + cornerRadius) - (bodies[i].p.y + d.y)
                            guard pen > 0 else { continue }
                            contactSum += SIMD3<Float>(d.x, d.y - cornerRadius, d.z)
                            cCount += 1
                        }
                        if cCount > 0 {
                            let arm = contactSum / cCount
                            let vc = bodies[i].v + simd_cross(bodies[i].w, arm)
                            let vn = vc.y
                            if iter == 0 && stepIdx > 2 && -vn > stepFloorClosing[i] {
                                stepFloorClosing[i] = -vn
                            }
                            if vn < 0 {
                                let rCrossN = SIMD3<Float>(-arm.z, 0, arm.x)
                                let kn = invMass + invInertia * (rCrossN.x * rCrossN.x + rCrossN.z * rCrossN.z)
                                let eEff: Float = (vn < -0.18 && stepIdx > 2) ? restitution : 0.0
                                let jn = max(0, (-(1.0 + eEff) * vn) / kn)
                                if jn > 0 {
                                    bodies[i].v.y = min(bodies[i].v.y + jn * invMass, 0.96)
                                    bodies[i].w += invInertia * SIMD3<Float>(arm.z * jn, 0, -arm.x * jn)
                                    let st = hypot(vc.x, vc.z)
                                    if st > 1e-5 {
                                        let tDir = SIMD3<Float>(vc.x / st, 0, vc.z / st)
                                        let rCrossT = simd_cross(arm, tDir)
                                        let kt = invMass + invInertia * simd_length_squared(rCrossT)
                                        let jt = min(friction * jn, st / kt)
                                        bodies[i].v -= (jt * invMass) * tDir
                                        bodies[i].w -= invInertia * simd_cross(arm, jt * tDir)
                                    }
                                }
                            }
                        }
                    }

                    // Visible inner bowl rim wall collision (velocity impulse only when closing; step 3 handles positional clamp)
                    if rhoCenter + geometry.boundingRadius > bowl.innerRimRadius - 0.001 {
                        for d in bodies[i].worldVerts {
                            let wx = bodies[i].p.x + d.x
                            let wz = bodies[i].p.z + d.z
                            let rho = hypot(wx, wz)
                            let penW = (rho + cornerRadius) - bowl.innerRimRadius
                            guard penW > 0 && rho > 1e-5 else { continue }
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
                                let kn = invMass + invInertia * simd_length_squared(rCrossN)
                                let eWall: Float = (vn < -0.14) ? wallRestitution : 0.0
                                let jn = max(0, (-(1.0 + eWall) * vn) / kn)
                                if jn > 0 {
                                    bodies[i].v += (jn * invMass) * normal
                                    bodies[i].w += invInertia * simd_cross(arm, jn * normal)
                                    let vt = vc - vn * normal
                                    let st = simd_length(vt)
                                    if st > 1e-5 {
                                        let tDir = vt / st
                                        let rCrossT = simd_cross(arm, tDir)
                                        let kt = invMass + invInertia * simd_length_squared(rCrossT)
                                        let jt = min(friction * 0.72 * jn, st / kt)
                                        bodies[i].v -= (jt * invMass) * tDir
                                        bodies[i].w -= invInertia * simd_cross(arm, jt * tDir)
                                    }
                                }
                            }
                        }
                    }
                }

                // 2b. True Die-to-Die 3D Convex Support Collision Solver (Q2)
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

                            // Directional convex support along +normal (body i) and -normal (body j)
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

                            // Weighted contact manifold arms within 2.5mm of support extreme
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

                            // Velocity impulse only when actually closing (prevents phantom repulsion drift between resting dice)
                            if vn < -0.025 {
                                let rICrossN = simd_cross(armI, normal)
                                let rJCrossN = simd_cross(armJ, normal)
                                let kn = 2.0 * invMass
                                    + invInertia * (simd_length_squared(rICrossN) + simd_length_squared(rJCrossN))
                                let eDie: Float = (vn < -0.10) ? dieRestitution : 0.0
                                let jn = max(0, (-(1.0 + eDie) * vn) / max(kn, 1e-5))

                                if jn > 0 {
                                    if -vn > 0.05 {
                                        bodies[i].isSettled = false
                                        bodies[i].settledCounter = 0
                                        bodies[j].isSettled = false
                                        bodies[j].settledCounter = 0
                                    }

                                    bodies[i].v -= (jn * invMass) * normal
                                    bodies[j].v += (jn * invMass) * normal
                                    bodies[i].w -= invInertia * simd_cross(armI, jn * normal)
                                    bodies[j].w += invInertia * simd_cross(armJ, jn * normal)

                                    let vt = vRel - vn * normal
                                    let st = simd_length(vt)
                                    if st > 1e-5 {
                                        let tDir = vt / st
                                        let rICrossT = simd_cross(armI, tDir)
                                        let rJCrossT = simd_cross(armJ, tDir)
                                        let kt = 2.0 * invMass
                                            + invInertia * (simd_length_squared(rICrossT) + simd_length_squared(rJCrossT))
                                        let jt = min(friction * 0.78 * jn, st / max(kt, 1e-5))
                                        bodies[i].v += (jt * invMass) * tDir
                                        bodies[j].v -= (jt * invMass) * tDir
                                        bodies[i].w += invInertia * simd_cross(armI, jt * tDir)
                                        bodies[j].w -= invInertia * simd_cross(armJ, jt * tDir)
                                    }
                                }
                            }

                            // Pure positional separation on final iteration (zero phantom drift velocity)
                            if iter == 3 && pen > 0.0003 {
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

                            // Anti-stacking natural slide-off (Q9): if one die sits atop another, gently slide it off
                            if iter == 0 && abs(normal.y) > 0.42 {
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
                                    // Steer toward bowl center so it doesn't slide into the wall
                                    let toCenter = SIMD2<Float>(-bodies[upperIdx].p.x, -bodies[upperIdx].p.z)
                                    let cLen = simd_length(toCenter)
                                    slideDir = cLen > 1e-4 ? (toCenter / cLen) : SIMD2<Float>(1, 0)
                                }
                                let slideAccel: Float = 3.8 * dt
                                bodies[upperIdx].v.x += slideDir.x * slideAccel
                                bodies[upperIdx].v.z += slideDir.y * slideAccel
                                bodies[upperIdx].w += SIMD3<Float>(slideDir.y, 0, -slideDir.x) * (12.0 * dt)
                            }
                        }
                    }
                }
            }

            // 3. Hard bowl floor support clamp, inner-rim clamp, dry Coulomb friction, tipping torque, Euler coin flutter, & jelly spring
            var allSettled = true
            for i in 0..<count {
                if bodies[i].isSettled {
                    // Still settle any tiny residual gummy wobble even after rigid motion stops
                    if matProf.hasJellyWobble && (abs(bodies[i].squashDisp) > 1e-4 || abs(bodies[i].squashVel) > 1e-3) {
                        let springAccel = -(jellyOmega * jellyOmega) * bodies[i].squashDisp
                            - (2.0 * jellyZeta * jellyOmega) * bodies[i].squashVel
                        bodies[i].squashVel += springAccel * dt
                        bodies[i].squashDisp += bodies[i].squashVel * dt
                        bodies[i].squashDisp = min(max(bodies[i].squashDisp, -0.24), 0.18)
                        if abs(bodies[i].squashDisp) >= 0.006 || abs(bodies[i].squashVel) >= 0.10 {
                            allSettled = false
                        }
                    }
                    continue
                }

                // Hard inner-rim containment clamp so no corner ever exits the visual bowl lip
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
                        if vOut > 0.06 {
                            bodies[i].v.x += (1.0 + wallRestitution * 0.45) * vOut * nx
                            bodies[i].v.z += (1.0 + wallRestitution * 0.45) * vOut * nz
                        } else if vOut > 0 {
                            bodies[i].v.x += vOut * nx
                            bodies[i].v.z += vOut * nz
                        }
                    }
                }

                let floorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                let supportY = floorY + bodies[i].supportOffset + cornerRadius
                if bodies[i].p.y <= supportY + 0.0003 {
                    stepTouching[i] = true
                    bodies[i].p.y = supportY
                    if bodies[i].v.y < 0 { bodies[i].v.y = 0 }

                    let supportArm: SIMD3<Float>
                    if isCube {
                        let rx = bodies[i].rot.columns.0 * coreHalf
                        let ry = bodies[i].rot.columns.1 * coreHalf
                        let rz = bodies[i].rot.columns.2 * coreHalf
                        func softSign(_ y: Float) -> Float {
                            min(max(y / 0.0025, -1.0), 1.0)
                        }
                        supportArm = -softSign(rx.y) * rx - softSign(ry.y) * ry - softSign(rz.y) * rz
                    } else {
                        var sum = SIMD3<Float>.zero
                        var wSum: Float = 0
                        for d in bodies[i].worldVerts {
                            let weight = max(0, 1.0 - (d.y - bodies[i].minVertY) / 0.0025)
                            if weight > 0 {
                                sum += d * weight
                                wSum += weight
                            }
                        }
                        supportArm = wSum > 0 ? (sum / wSum) : .zero
                    }

                    let tipTorque = simd_cross(supportArm, SIMD3<Float>(0, gravity * matProf.massScale, 0))
                    bodies[i].w += (invInertia * tipTorque) * dt

                    let faceCheck = geometry.restingValue(orientation: bodies[i].q)

                    // Coin Euler's disk precessing rim wobble + accelerating micro-clicks (Q4 + Q10)
                    if shapeProf.eulerCoinFlutter
                        && faceCheck.alignment > 0.90
                        && faceCheck.alignment < 0.9965
                        && abs(bodies[i].v.y) < 0.12 {
                        let tilt = acos(min(1.0, max(-1.0, faceCheck.alignment)))
                        // Subtle gyroscopic precession around Y keeps the coin rim ringing as tilt drops
                        if abs(bodies[i].w.y) < 8.0 {
                            let spinSign: Float = bodies[i].w.y >= 0 ? 1.0 : -1.0
                            bodies[i].w.y += spinSign * 14.0 * dt
                        }
                        // Emit accelerating crisp flutter ticks as tilt narrows from 22° down to 3°
                        let tiltFrac = min(1.0, max(0.0, tilt / 0.38))
                        let interval = 0.032 + Double(tiltFrac) * 0.048
                        if currentTime - bodies[i].lastFlutterTime >= interval && simd_length(bodies[i].w) > 1.2 {
                            bodies[i].lastFlutterTime = currentTime
                            let flutterIntensity = min(0.55, max(0.14, 0.18 + tiltFrac * 0.34))
                            impacts.append(MultiBodyImpact(
                                time: currentTime,
                                kind: .coinFlutter,
                                intensity: flutterIntensity,
                                azimuth: nil,
                                bodyIndex: i
                            ))
                        }
                        // Lighter slap damping during coin wobble so the flutter lasts ~0.25-0.40s
                        let coinDamp = exp(-5.2 * dt)
                        bodies[i].w.x *= coinDamp
                        bodies[i].w.z *= coinDamp
                    } else if faceCheck.alignment > 0.972 && simd_length(bodies[i].w) < 4.5 {
                        let slapDamp = exp(-16.0 * dt)
                        bodies[i].w.x *= slapDamp
                        bodies[i].w.z *= slapDamp
                    }

                    // Surface friction: flat-face sliding uses true dry Coulomb constant deceleration (crisp stop, zero ice-rink drift!)
                    let isFlatSettling = faceCheck.alignment > 0.985
                        || (faceCheck.alignment > 0.972 && simd_length(bodies[i].w) < 5.0)
                    if isFlatSettling {
                        let slideDecel = max(2.4, friction * gravity * 1.25)
                        let hSpeed = hypot(bodies[i].v.x, bodies[i].v.z)
                        let dv = slideDecel * dt
                        if hSpeed <= dv {
                            bodies[i].v.x = 0
                            bodies[i].v.z = 0
                        } else {
                            let s = (hSpeed - dv) / hSpeed
                            bodies[i].v.x *= s
                            bodies[i].v.z *= s
                        }

                        // Torsional yaw dry friction brings flat-face spin cleanly to zero
                        let yawDecel = max(14.0, friction * gravity * 5.2)
                        let dw = yawDecel * dt
                        if abs(bodies[i].w.y) <= dw {
                            bodies[i].w.y = 0
                        } else {
                            bodies[i].w.y -= copysign(dw, bodies[i].w.y)
                        }
                    } else {
                        // Still tumbling on corners/edges: preserve natural rolling momentum
                        bodies[i].v.x *= rollingDrag
                        bodies[i].v.z *= rollingDrag
                        bodies[i].w.y *= yawDrag
                    }
                    if simd_length(bodies[i].w) < 4.2 {
                        let tiltDamp: Float = shapeProf.eulerCoinFlutter ? 0.975 : 0.945
                        bodies[i].w.x *= tiltDamp
                        bodies[i].w.z *= tiltDamp
                    }
                }

                // 4. Underdamped gummy jelly spring oscillator (Q11)
                if matProf.hasJellyWobble {
                    let hitEnergy = max(stepFloorClosing[i], max(stepRimClosing[i] * 0.85, (stepDieBodyIndex == i ? stepDieClosing * 0.75 : 0)))
                    if hitEnergy > 0.12 {
                        bodies[i].squashVel -= min(4.8, hitEnergy * 4.2)
                    }
                    let springAccel = -(jellyOmega * jellyOmega) * bodies[i].squashDisp
                        - (2.0 * jellyZeta * jellyOmega) * bodies[i].squashVel
                    bodies[i].squashVel += springAccel * dt
                    bodies[i].squashDisp += bodies[i].squashVel * dt
                    bodies[i].squashDisp = min(max(bodies[i].squashDisp, -0.24), 0.18)
                }

                // 5. Record real impulse-scaled audio/haptic events (Q10)
                if stepFloorClosing[i] > 0.14 && (currentTime - lastFloorSoundTime[i]) > 0.055 {
                    lastFloorSoundTime[i] = currentTime
                    let intensity = min(1.0, max(0.16, stepFloorClosing[i] / 1.15))
                    impacts.append(MultiBodyImpact(
                        time: currentTime,
                        kind: .floor,
                        intensity: intensity,
                        azimuth: nil,
                        bodyIndex: i
                    ))
                }
                if stepRimClosing[i] > 0.14 && (currentTime - lastRimSoundTime[i]) > 0.060 {
                    lastRimSoundTime[i] = currentTime
                    let intensity = min(1.0, max(0.18, stepRimClosing[i] / 1.05))
                    impacts.append(MultiBodyImpact(
                        time: currentTime,
                        kind: .rim,
                        intensity: intensity,
                        azimuth: stepRimAzimuth[i],
                        bodyIndex: i
                    ))
                }

                // 6. Anti-wedging near rim & crisp flat rest check (Q9)
                let faceCheck = geometry.restingValue(orientation: bodies[i].q)
                let linSpeed = simd_length(bodies[i].v)
                let angSpeed = simd_length(bodies[i].w)
                let rhoNow = hypot(bodies[i].p.x, bodies[i].p.z)

                if stepTouching[i] && linSpeed < 0.055 && angSpeed < 1.1 && faceCheck.alignment < 0.992 {
                    bodies[i].wedgedCounter += 1
                    if bodies[i].wedgedCounter >= 14 {
                        bodies[i].wedgedCounter = 0
                        if rhoNow > 1e-4 {
                            bodies[i].v.x += (-bodies[i].p.x / rhoNow) * 0.14
                            bodies[i].v.z += (-bodies[i].p.z / rhoNow) * 0.14
                        }
                        bodies[i].w += SIMD3<Float>(0.9, 0, -0.7)
                    }
                } else {
                    bodies[i].wedgedCounter = 0
                }

                if stepTouching[i] && faceCheck.alignment > 0.992 && linSpeed < 0.06 && angSpeed < 1.6 {
                    bodies[i].v.x *= 0.72
                    bodies[i].v.z *= 0.72
                    bodies[i].w *= 0.76
                }

                let jellyQuiet = !matProf.hasJellyWobble
                    || (abs(bodies[i].squashDisp) < 0.008 && abs(bodies[i].squashVel) < 0.12)

                if stepTouching[i] && linSpeed < 0.022 && angSpeed < 0.55 && faceCheck.alignment > 0.996 {
                    bodies[i].settledCounter += 1
                    if bodies[i].settledCounter >= 3 && !bodies[i].isSettled {
                        // Lock cleanly onto the resting flat pose so zero residual creep can occur
                        let flatQ = alignFlatPreservingYaw(orientation: bodies[i].q, value: faceCheck.value, geometry: geometry)
                        let restFloorY = bowl.floorHeight(atRadius: hypot(bodies[i].p.x, bodies[i].p.z))
                        bodies[i].q = flatQ
                        bodies[i].p.y = restFloorY + geometry.supportHeight(orientation: flatQ)
                        bodies[i].v = .zero
                        bodies[i].w = .zero
                        refreshWorldVerts(&bodies[i])
                        bodies[i].isSettled = true
                        bodies[i].settledTime = currentTime
                    }
                } else {
                    bodies[i].settledCounter = 0
                    bodies[i].isSettled = false
                }

                if !bodies[i].isSettled || !jellyQuiet {
                    allSettled = false
                }

            }

            // Die-to-die impact recording (shared across the pair)
            if stepDieClosing > 0.10 && (currentTime - lastDieSoundTime) > 0.045 {
                lastDieSoundTime = currentTime
                let intensity = min(1.0, max(0.18, stepDieClosing / 0.95))
                impacts.append(MultiBodyImpact(
                    time: currentTime,
                    kind: .dieCollision,
                    intensity: intensity,
                    azimuth: nil,
                    bodyIndex: stepDieBodyIndex
                ))
            }

            let phase = currentTime < 0.18 ? "launch" : "tumble"
            keyframes.append(MultiBodyKeyframe(
                time: currentTime,
                poses: bodies.map { makePose($0, phase: phase) }
            ))

            if allSettled && stepIdx > 12 {
                break
            }
        }

        // Final crisp flat alignment preserving natural resting yaw and bowl floor contact
        var settledFaces: [Int] = []
        var settledTimes: [Double] = []
        var finalPositions: [SIMD3<Float>] = []
        var finalOrientations: [simd_quatf] = []
        var finalPoses: [DicePose] = []
        let finalTime = currentTime + 0.025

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
