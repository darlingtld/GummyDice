import Foundation
import simd

/// Recorded keyframe from the 240Hz rigid-body physics simulation (sampled at 120Hz for smooth interpolation).
public struct PhysicsKeyframe: Sendable, Equatable {
    public let time: Double
    public let position: SIMD3<Float>
    public let orientation: simd_quatf
    public let squashScaleY: Float
    public let lowestPointY: Float
}

/// Real physical collision impact emitted directly by the impulse solver.
public struct PhysicsImpact: Sendable, Equatable {
    public enum Surface: Sendable, Equatable {
        case tabletop
        case dishRim
    }
    public let time: Double
    public let surface: Surface
    public let speed: Float // Closing speed in m/s
}

/// Complete real-physics roll trajectory computed at t = 0.
public struct SimulatedRollResult: Sendable {
    public let keyframes: [PhysicsKeyframe]
    public let impacts: [PhysicsImpact]
    public let duration: Double
    public let restingFace: Int
    public let finalPosition: SIMD3<Float>
    public let finalOrientation: simd_quatf
}

/// Pure Swift 3D rigid-body impulse physics simulator for a chubby rounded cube (Minkowski sum of core box + 8 corner spheres)
/// inside a circular frosted dish (`y >= 0`, `sqrt(x² + z²) <= dishRadius`).
public enum RigidBodyDiceSimulator {
    /// Local face normals matching RoundedCubeMath (+Y=1, -Y=6, +X=2, -X=5, +Z=3, -Z=4).
    private static let faceNormals: [(face: Int, normal: SIMD3<Float>)] = [
        (1, SIMD3<Float>(0, 1, 0)),
        (6, SIMD3<Float>(0, -1, 0)),
        (2, SIMD3<Float>(1, 0, 0)),
        (5, SIMD3<Float>(-1, 0, 0)),
        (3, SIMD3<Float>(0, 0, 1)),
        (4, SIMD3<Float>(0, 0, -1)),
    ]

    /// The 8 vertices of the inner core box `[-a, +a]^3`.
    private static let unitCorners: [SIMD3<Float>] = [
        SIMD3<Float>(-1, -1, -1),
        SIMD3<Float>(-1, -1,  1),
        SIMD3<Float>(-1,  1, -1),
        SIMD3<Float>(-1,  1,  1),
        SIMD3<Float>( 1, -1, -1),
        SIMD3<Float>( 1, -1,  1),
        SIMD3<Float>( 1,  1, -1),
        SIMD3<Float>( 1,  1,  1),
    ]

    public struct ThrowParameters: Sendable {
        public var linearVelocity: SIMD3<Float>
        public var angularVelocity: SIMD3<Float>
        public var restitution: Float
        public var wallRestitution: Float
        public var friction: Float
        public var rollingDrag: Float
        public var maxDuration: Double
    }

    /// Detects which die face (1..6) is pointing most closely straight up (+Y) for a given orientation.
    public static func topFace(for orientation: simd_quatf) -> (face: Int, alignment: Float) {
        let rot = simd_float3x3(orientation)
        var bestFace = 1
        var bestDot: Float = -2.0
        for item in faceNormals {
            let worldN = rot * item.normal
            if worldN.y > bestDot {
                bestDot = worldN.y
                bestFace = item.face
            }
        }
        return (bestFace, bestDot)
    }

    /// Computes a cube-symmetry rotation `Q_sym` in the 24-element octahedral group such that
    /// right-multiplying `q * Q_sym` relabels `desiredFace` onto `naturalFace` while keeping the exact 3D cube silhouette.
    public static func cubeSymmetryRemap(from desiredFace: Int, to naturalFace: Int) -> simd_quatf {
        // q_natural * n_natural == +Y  =>  (q_natural * Q_sym) * n_desired == +Y  iff  Q_sym * n_desired == n_natural
        let qDesiredUp = RoundedCubeMath.targetFaceUpQuaternion(face: desiredFace)
        let qNaturalUp = RoundedCubeMath.targetFaceUpQuaternion(face: naturalFace)
        // qNaturalUp.inverse * qDesiredUp maps local desiredFace normal to local naturalFace normal!
        return qNaturalUp.inverse * qDesiredUp
    }

    /// Runs a real 120Hz Newtonian rigid-body impulse simulation from exact `(startPosition, startOrientation)`.
    /// Pass `recordTrace: false` during fast throw-candidate probing to avoid array allocations.
    public static func simulate(
        startPosition: SIMD3<Float>,
        startOrientation: simd_quatf,
        edgeLength: Float,
        cornerRadius: Float,
        dishRadius: Float,
        params: ThrowParameters,
        recordTrace: Bool = true
    ) -> SimulatedRollResult {
        let dt: Float = 1.0 / 120.0
        let gravity: Float = 9.81
        let coreHalf = max(0.001, edgeLength * 0.5 - cornerRadius)

        // Solid cube isotropic inertia tensor: I = (1/6) * m * s^2 (m = 1.0)
        let invMass: Float = 1.0
        let invInertia: Float = 6.0 / (edgeLength * edgeLength)

        var p = startPosition
        var q = simd_normalize(startOrientation)
        var v = params.linearVelocity
        var w = params.angularVelocity

        // Ensure starting height doesn't penetrate tabletop
        let initSupport = RoundedCubeMath.supportHeight(orientation: q, edgeLength: edgeLength, cornerRadius: cornerRadius)
        if p.y < initSupport { p.y = initSupport }

        // Subtle physical damped-spring jelly squash driven ONLY by real impact forces
        var squashDisp: Float = 0.0
        var squashVel: Float = 0.0
        let springOmega: Float = 36.0
        let springDamping: Float = 11.0

        var keyframes: [PhysicsKeyframe] = []
        var impacts: [PhysicsImpact] = []
        var lastTableImpactTime: Double = -1.0
        var lastWallImpactTime: Double = -1.0

        if recordTrace {
            keyframes.reserveCapacity(360)
            let initialLowest = max(0, p.y - initSupport)
            keyframes.append(PhysicsKeyframe(
                time: 0,
                position: p,
                orientation: q,
                squashScaleY: 1.0,
                lowestPointY: initialLowest
            ))
        }

        let maxSteps = Int(params.maxDuration / Double(dt))
        var settledCounter = 0
        var currentTime: Double = 0

        for stepIdx in 1...maxSteps {
            currentTime = Double(stepIdx) * Double(dt)

            // 1. Gravity & semi-implicit Euler integration
            v.y -= gravity * dt
            p += v * dt

            let wSpeed = simd_length(w)
            if wSpeed > 1e-5 {
                let dq = simd_quatf(angle: wSpeed * dt, axis: w / wSpeed)
                q = simd_normalize(dq * q)
            }

            // 2. Tabletop (y = 0) & circular dish rim sequential-impulse solver (3 iterations at 120Hz)
            var stepMaxTableClosing: Float = 0
            var stepMaxWallClosing: Float = 0
            var touchingTable = false
            let rot = simd_float3x3(q)
            let rx = rot.columns.0 * coreHalf
            let ry = rot.columns.1 * coreHalf
            let rz = rot.columns.2 * coreHalf

            // Unrolled 8 world-space inner-box corner offsets (zero heap allocation!)
            let d0 = -rx - ry - rz
            let d1 = -rx - ry + rz
            let d2 = -rx + ry - rz
            let d3 = -rx + ry + rz
            let d4 =  rx - ry - rz
            let d5 =  rx - ry + rz
            let d6 =  rx + ry - rz
            let d7 =  rx + ry + rz

            for iter in 0..<3 {
                // Fast-path AABB check: skip tabletop loop when cube is airborne
                if p.y - (abs(rx.y) + abs(ry.y) + abs(rz.y) + cornerRadius) < 0 {
                    touchingTable = true
                    @inline(__always)
                    func solveFloor(_ d: SIMD3<Float>) {
                        let pen = cornerRadius - (p.y + d.y)
                        guard pen > 0 else { return }
                        let arm = SIMD3<Float>(d.x, d.y - cornerRadius, d.z)
                        let vc = v + simd_cross(w, arm)
                        let vn = vc.y
                        if iter == 0 && -vn > stepMaxTableClosing { stepMaxTableClosing = -vn }
                        let rCrossN = SIMD3<Float>(-arm.z, 0, arm.x)
                        let kn = invMass + invInertia * (rCrossN.x * rCrossN.x + rCrossN.z * rCrossN.z)
                        let eEff: Float = (vn < -0.16) ? params.restitution : 0.0
                        let bias: Float = (0.24 / dt) * max(0, pen - 0.00012)
                        let jn = max(0, (-(1.0 + eEff) * vn + bias) / kn)
                        if jn > 0 {
                            v.y += jn * invMass
                            w += invInertia * SIMD3<Float>(arm.z * jn, 0, -arm.x * jn)
                            let st = hypot(vc.x, vc.z)
                            if st > 1e-5 {
                                let tDir = SIMD3<Float>(vc.x / st, 0, vc.z / st)
                                let rCrossT = simd_cross(arm, tDir)
                                let kt = invMass + invInertia * simd_length_squared(rCrossT)
                                let jt = min(params.friction * jn, st / kt)
                                v -= (jt * invMass) * tDir
                                w -= invInertia * simd_cross(arm, jt * tDir)
                            }
                        }
                    }
                    solveFloor(d0); solveFloor(d1); solveFloor(d2); solveFloor(d3)
                    solveFloor(d4); solveFloor(d5); solveFloor(d6); solveFloor(d7)
                }

                // Fast-path radial check: skip dish-rim loop when cube is well inside dish
                let boundRho = hypot(p.x, p.z) + edgeLength * 0.87
                if boundRho > dishRadius {
                    @inline(__always)
                    func solveWall(_ d: SIMD3<Float>) {
                        let wx = p.x + d.x
                        let wz = p.z + d.z
                        let rho = hypot(wx, wz)
                        let penW = (rho + cornerRadius) - dishRadius
                        guard penW > 0 && rho > 1e-5 else { return }
                        let normal = SIMD3<Float>(-wx / rho, 0, -wz / rho)
                        let arm = d - cornerRadius * normal
                        let vc = v + simd_cross(w, arm)
                        let vn = simd_dot(vc, normal)
                        if iter == 0 && -vn > stepMaxWallClosing { stepMaxWallClosing = -vn }
                        let rCrossN = simd_cross(arm, normal)
                        let kn = invMass + invInertia * simd_length_squared(rCrossN)
                        let eWall: Float = (vn < -0.14) ? params.wallRestitution : 0.0
                        let biasW: Float = (0.28 / dt) * max(0, penW - 0.00012)
                        let jn = max(0, (-(1.0 + eWall) * vn + biasW) / kn)
                        if jn > 0 {
                            v += (jn * invMass) * normal
                            w += invInertia * simd_cross(arm, jn * normal)
                            let vt = vc - vn * normal
                            let st = simd_length(vt)
                            if st > 1e-5 {
                                let tDir = vt / st
                                let rCrossT = simd_cross(arm, tDir)
                                let kt = invMass + invInertia * simd_length_squared(rCrossT)
                                let jt = min(params.friction * 0.72 * jn, st / kt)
                                v -= (jt * invMass) * tDir
                                w -= invInertia * simd_cross(arm, jt * tDir)
                            }
                        }
                    }
                    solveWall(d0); solveWall(d1); solveWall(d2); solveWall(d3)
                    solveWall(d4); solveWall(d5); solveWall(d6); solveWall(d7)
                }
            }

            // 3. Hard geometric support clamp (mathematically guarantees zero clipping!)
            let supportY = (abs(rx.y) + abs(ry.y) + abs(rz.y)) + cornerRadius
            if p.y < supportY {
                p.y = supportY
                if v.y < 0 { v.y = 0 }
            }
            let maxCenterRadius = max(0.005, dishRadius - edgeLength * 0.56)
            let centerRho = hypot(p.x, p.z)
            if centerRho > maxCenterRadius {
                let clampScale = maxCenterRadius / centerRho
                p.x *= clampScale
                p.z *= clampScale
            }

            // 4. Record real physical impacts & kick subtle jelly squash spring
            if recordTrace {
                if stepMaxTableClosing > 0.14 && (currentTime - lastTableImpactTime) > 0.065 {
                    lastTableImpactTime = currentTime
                    impacts.append(PhysicsImpact(time: currentTime, surface: .tabletop, speed: stepMaxTableClosing))
                    squashVel -= min(stepMaxTableClosing * 1.45, 3.6)
                }
                if stepMaxWallClosing > 0.16 && (currentTime - lastWallImpactTime) > 0.075 {
                    lastWallImpactTime = currentTime
                    impacts.append(PhysicsImpact(time: currentTime, surface: .dishRim, speed: stepMaxWallClosing))
                }
            }

            // 5. Realistic air & tabletop rolling resistance
            let linDrag: Float = touchingTable ? (params.rollingDrag * 0.55) : 0.12
            let angDrag: Float = touchingTable ? params.rollingDrag : 0.15
            v *= exp(-linDrag * dt)
            w *= exp(-angDrag * dt)

            if recordTrace {
                let acc = -springOmega * springOmega * squashDisp - springDamping * squashVel
                squashVel += acc * dt
                squashDisp += squashVel * dt
                let scaleY = min(max(1.0 + squashDisp, 0.84), 1.14)

                keyframes.append(PhysicsKeyframe(
                    time: currentTime,
                    position: p,
                    orientation: q,
                    squashScaleY: scaleY,
                    lowestPointY: max(0, p.y - supportY) * scaleY
                ))
            }

            // 6. Natural physical rest check
            let faceCheck = topFace(for: q)
            let linSpeed = simd_length(v)
            let angSpeed = simd_length(w)
            if touchingTable && linSpeed < 0.016 && angSpeed < 0.24 && faceCheck.alignment > 0.9985 {
                settledCounter += 1
                if settledCounter >= 7 { // ~0.058s genuinely at rest
                    break
                }
            } else {
                settledCounter = 0
            }
        }

        let landed = topFace(for: q)
        let flatTarget = alignFlatPreservingYaw(orientation: q, face: landed.face)
        let flatSupport = RoundedCubeMath.supportHeight(orientation: flatTarget, edgeLength: edgeLength, cornerRadius: cornerRadius)
        let finalPos = SIMD3<Float>(p.x, flatSupport, p.z)
        let finalTime = currentTime + 0.025
        if recordTrace {
            keyframes.append(PhysicsKeyframe(
                time: finalTime,
                position: finalPos,
                orientation: flatTarget,
                squashScaleY: 1.0,
                lowestPointY: 0
            ))
        }

        return SimulatedRollResult(
            keyframes: keyframes,
            impacts: impacts,
            duration: finalTime,
            restingFace: landed.face,
            finalPosition: finalPos,
            finalOrientation: flatTarget
        )
    }


    /// Removes any tiny residual tilt (<2°) at rest while keeping the die's natural resting yaw angle intact.
    private static func alignFlatPreservingYaw(orientation q: simd_quatf, face: Int) -> simd_quatf {
        let baseQ = RoundedCubeMath.targetFaceUpQuaternion(face: face)
        // Extract yaw twist around world +Y from q * baseQ.inverse
        let delta = q * baseQ.inverse
        let yaw = 2.0 * atan2(delta.imag.y, delta.real)
        return simd_normalize(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * baseQ)
    }
}
