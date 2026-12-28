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
    public let totalRevolutions: Float
    public let restingFace: Int
    public let finalPosition: SIMD3<Float>
    public let finalOrientation: simd_quatf
}

/// Pure Swift 3D rigid-body impulse physics simulator for convex rounded dice (Minkowski sum of core vertices + rounding sphere)
/// inside a circular frosted dish (`y >= 0`, `sqrt(x² + z²) <= dishRadius`).
public enum RigidBodyDiceSimulator {
    public struct ThrowParameters: Sendable {
        public var linearVelocity: SIMD3<Float>
        public var angularVelocity: SIMD3<Float>
        public var restitution: Float
        public var wallRestitution: Float
        public var friction: Float
        public var rollingDrag: Float
        public var yawDrag: Float
        public var saucerSlope: Float
        public var maxSwayRadius: Float
        public var maxDuration: Double
    }

    /// Runs a real 120Hz Newtonian rigid-body impulse simulation from exact `(startPosition, startOrientation)`.
    /// Pass `recordTrace: false` during fast throw-candidate probing to avoid array allocations.
    public static func simulate(
        startPosition: SIMD3<Float>,
        startOrientation: simd_quatf,
        geometry: DieGeometry,
        dishRadius: Float,
        params: ThrowParameters,
        recordTrace: Bool = true
    ) -> SimulatedRollResult {
        let dt: Float = 1.0 / 120.0
        let gravity: Float = 9.81
        let edgeLength = geometry.size
        let cornerRadius = geometry.roundingRadius
        let isCube = geometry.kind.isCube
        let coreHalf = max(0.001, edgeLength * 0.5 - cornerRadius)

        let invMass: Float = 1.0
        let invInertia: Float = geometry.invInertia

        var p = startPosition
        var q = simd_normalize(startOrientation)
        var v = params.linearVelocity
        var w = params.angularVelocity

        // Ensure starting height doesn't penetrate tabletop
        let initSupport = geometry.supportHeight(orientation: q)
        if p.y < initSupport { p.y = initSupport }

        // Subtle high-durometer silicone micro-cushion on hard impacts only (no exaggerated cartoon wobble)
        var squashDisp: Float = 0.0
        var squashVel: Float = 0.0
        let springOmega: Float = 48.0
        let springDamping: Float = 18.0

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
        var integratedRadians: Float = 0
        var worldVerts = isCube ? [] : Array(repeating: SIMD3<Float>.zero, count: geometry.coreVertices.count)

        for stepIdx in 1...maxSteps {
            currentTime = Double(stepIdx) * Double(dt)

            // 1. Gravity + smooth glazed-saucer centering (keeps vigorous tumbling centered in the dish!)
            v.y -= gravity * dt
            if hypot(v.x, v.z) > 0.025 || simd_length(w) > 2.5 || p.y > edgeLength * 0.56 {
                v.x += (-params.saucerSlope * p.x - 4.2 * v.x) * dt
                v.z += (-params.saucerSlope * p.z - 4.2 * v.z) * dt
            }
            p += v * dt

            let wSpeed = simd_length(w)
            if wSpeed > 1e-5 {
                let stepAngle = wSpeed * dt
                integratedRadians += stepAngle
                let dq = simd_quatf(angle: stepAngle, axis: w / wSpeed)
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

            // Unrolled 8 world-space inner-box corner offsets for D6 (exact legacy path, zero heap allocation)
            let d0 = -rx - ry - rz
            let d1 = -rx - ry + rz
            let d2 = -rx + ry - rz
            let d3 = -rx + ry + rz
            let d4 =  rx - ry - rz
            let d5 =  rx - ry + rz
            let d6 =  rx + ry - rz
            let d7 =  rx + ry + rz

            var minVertY: Float = .greatestFiniteMagnitude
            let stepSupportOffset: Float
            if isCube {
                stepSupportOffset = abs(rx.y) + abs(ry.y) + abs(rz.y)
            } else {
                for i in 0..<geometry.coreVertices.count {
                    let d = rot * geometry.coreVertices[i]
                    worldVerts[i] = d
                    if d.y < minVertY { minVertY = d.y }
                }
                stepSupportOffset = -minVertY
            }

            for iter in 0..<3 {
                // Symmetric Contact-Manifold floor solver:
                // 1 corner -> full corner torque; 2 corners -> exact edge torque; flat face -> zero phantom rocking!
                if p.y - (stepSupportOffset + cornerRadius) < 0 {
                    touchingTable = true
                    var contactSum = SIMD3<Float>.zero
                    var maxPen: Float = 0
                    var count: Float = 0

                    @inline(__always)
                    func accumFloor(_ d: SIMD3<Float>) {
                        let pen = cornerRadius - (p.y + d.y)
                        guard pen > 0 else { return }
                        contactSum += SIMD3<Float>(d.x, d.y - cornerRadius, d.z)
                        if pen > maxPen { maxPen = pen }
                        count += 1
                    }
                    if isCube {
                        accumFloor(d0); accumFloor(d1); accumFloor(d2); accumFloor(d3)
                        accumFloor(d4); accumFloor(d5); accumFloor(d6); accumFloor(d7)
                    } else {
                        for d in worldVerts {
                            accumFloor(d)
                        }
                    }

                    if count > 0 {
                        let arm = contactSum / count
                        let vc = v + simd_cross(w, arm)
                        let vn = vc.y
                        if iter == 0 && stepIdx > 2 && -vn > stepMaxTableClosing {
                            stepMaxTableClosing = -vn
                        }
                        let rCrossN = SIMD3<Float>(-arm.z, 0, arm.x)
                        let kn = invMass + invInertia * (rCrossN.x * rCrossN.x + rCrossN.z * rCrossN.z)
                        let eEff: Float = (vn < -0.18 && stepIdx > 2) ? params.restitution : 0.0
                        let bias: Float = min(0.16, (0.20 / dt) * max(0, maxPen - 0.00015))
                        let jn = max(0, (-(1.0 + eEff) * vn + bias) / kn)
                        if jn > 0 {
                            v.y = min(v.y + jn * invMass, 0.90) // Prevent spinning corner-vault from launching into overhead camera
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
                }

                // Soft inner containment ring so the die never flies wildly across the whole screen
                let activeRadius = min(dishRadius, params.maxSwayRadius + edgeLength * 0.56)
                let boundRho = hypot(p.x, p.z) + edgeLength * 0.87
                if boundRho > activeRadius {
                    @inline(__always)
                    func solveWall(_ d: SIMD3<Float>) {
                        let wx = p.x + d.x
                        let wz = p.z + d.z
                        let rho = hypot(wx, wz)
                        let penW = (rho + cornerRadius) - activeRadius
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
                    if isCube {
                        solveWall(d0); solveWall(d1); solveWall(d2); solveWall(d3)
                        solveWall(d4); solveWall(d5); solveWall(d6); solveWall(d7)
                    } else {
                        for d in worldVerts {
                            solveWall(d)
                        }
                    }
                }
            }

            // 3. Hard geometric support clamp + exact gravity tipping torque around lowest support corner/edge!
            // Without explicit support torque, clamping `p.y = supportY` would suppress penetration-based tipping and leave a 4° tilt hanging.
            let supportY = stepSupportOffset + cornerRadius
            if p.y <= supportY + 0.0003 {
                touchingTable = true
                p.y = supportY
                if v.y < 0 { v.y = 0 }
                let supportArm: SIMD3<Float>
                if isCube {
                    // Vector from center of mass to lowest point(s) of core box (vanishes when flat on a face!)
                    func softSign(_ y: Float) -> Float {
                        // Smooth deadband within 2.5mm (~9° tilt) so flat-settling faces stop cleanly without micro-buzzing
                        let s = y / 0.0025
                        return min(max(s, -1.0), 1.0)
                    }
                    supportArm = -softSign(rx.y) * rx - softSign(ry.y) * ry - softSign(rz.y) * rz
                } else {
                    var sum = SIMD3<Float>.zero
                    var wSum: Float = 0
                    for d in worldVerts {
                        let weight = max(0, 1.0 - (d.y - minVertY) / 0.0025)
                        if weight > 0 {
                            sum += d * weight
                            wSum += weight
                        }
                    }
                    supportArm = wSum > 0 ? (sum / wSum) : .zero
                }
                // Normal reaction N = (0, mg, 0) applied at `supportArm` creates torque `supportArm × (0, mg, 0)`
                let tipTorque = simd_cross(supportArm, SIMD3<Float>(0, gravity, 0))
                w += (invInertia * tipTorque) * dt

                // Inelastic face-slap loss ONLY during final low-energy settling rock (never brakes fast mid-roll tumbling!)
                let currentAlign: Float = isCube
                    ? max(abs(rot.columns.0.y), max(abs(rot.columns.1.y), abs(rot.columns.2.y)))
                    : geometry.restingValue(orientation: q).alignment
                if currentAlign > 0.972 && simd_length(w) < 4.5 {
                    let slapDamp = exp(-16.0 * dt)
                    w.x *= slapDamp
                    w.z *= slapDamp
                }
            }
            let maxCenterRadius = params.maxSwayRadius
            let centerRho = hypot(p.x, p.z)
            if centerRho > maxCenterRadius {
                let clampScale = maxCenterRadius / centerRho
                p.x *= clampScale
                p.z *= clampScale
            }

            // 4. Record real physical impacts & kick subtle high-durometer micro-cushion
            if recordTrace {
                if stepMaxTableClosing > 0.12 && (currentTime - lastTableImpactTime) > 0.055 {
                    lastTableImpactTime = currentTime
                    impacts.append(PhysicsImpact(time: currentTime, surface: .tabletop, speed: stepMaxTableClosing))
                    squashVel -= min(stepMaxTableClosing * 0.55, 1.1)
                }
                if stepMaxWallClosing > 0.16 && (currentTime - lastWallImpactTime) > 0.075 {
                    lastWallImpactTime = currentTime
                    impacts.append(PhysicsImpact(time: currentTime, surface: .dishRim, speed: stepMaxWallClosing))
                }
            }

            // 5. Decoupled linear vs angular drag: high horizontal linear damping keeps the die in place,
            // while low angular drag lets it tumble briskly through many full 360° revolutions!
            let linDrag: Float = touchingTable ? 4.8 : 0.35
            let tumbleDrag: Float = touchingTable ? params.rollingDrag : 0.08
            let ySpinDrag: Float = touchingTable ? params.yawDrag : 0.06
            v.x *= exp(-linDrag * dt)
            v.z *= exp(-linDrag * dt)
            v.y *= exp(-0.12 * dt)
            w.x *= exp(-tumbleDrag * dt)
            w.z *= exp(-tumbleDrag * dt)
            w.y *= exp(-ySpinDrag * dt)

            if recordTrace {
                let acc = -springOmega * springOmega * squashDisp - springDamping * squashVel
                squashVel += acc * dt
                squashDisp += squashVel * dt
                let scaleY = min(max(1.0 + squashDisp, 0.94), 1.03)

                keyframes.append(PhysicsKeyframe(
                    time: currentTime,
                    position: p,
                    orientation: q,
                    squashScaleY: scaleY,
                    lowestPointY: max(0, p.y - supportY) * scaleY
                ))
            }

            // 6. Crisp flat-face static stiction & natural rest check (prevents mushy floating-point tail decay)
            let faceCheck = geometry.restingValue(orientation: q)
            let linSpeed = simd_length(v)
            let angSpeed = simd_length(w)
            if touchingTable && faceCheck.alignment > 0.992 && linSpeed < 0.06 && angSpeed < 1.6 {
                v.x *= 0.72
                v.z *= 0.72
                w *= 0.76
            }
            if touchingTable && linSpeed < 0.030 && angSpeed < 0.65 && faceCheck.alignment > 0.996 {
                settledCounter += 1
                if settledCounter >= 4 {
                    break
                }
            } else {
                settledCounter = 0
            }
        }

        let landed = geometry.restingValue(orientation: q)
        let flatTarget = alignFlatPreservingYaw(orientation: q, value: landed.value, geometry: geometry)
        let flatSupport = geometry.supportHeight(orientation: flatTarget)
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
            totalRevolutions: integratedRadians / (2.0 * .pi),
            restingFace: landed.value,
            finalPosition: finalPos,
            finalOrientation: flatTarget
        )
    }

    /// Removes any tiny residual tilt (<2°) at rest while keeping the die's natural resting yaw angle intact.
    private static func alignFlatPreservingYaw(orientation q: simd_quatf, value: Int, geometry: DieGeometry) -> simd_quatf {
        let baseQ = geometry.restingOrientation(value: value)
        // Extract yaw twist around world +Y from q * baseQ.inverse
        let delta = q * baseQ.inverse
        let yaw = 2.0 * atan2(delta.imag.y, delta.real)
        return simd_normalize(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) * baseQ)
    }
}
