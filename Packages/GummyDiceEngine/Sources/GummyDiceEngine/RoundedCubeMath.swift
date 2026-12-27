import Foundation
import simd

/// Exact geometric math for a chubby rounded d6 cube (Minkowski sum of core box + sphere).
public enum RoundedCubeMath {
    /// Standard opposite-faces-sum-to-7 die layout:
    /// +Y = 1, -Y = 6, +X = 2, -X = 5, +Z = 3, -Z = 4.
    /// Returns the quaternion that rotates local face `face` straight up (+Y).
    public static func targetFaceUpQuaternion(face: Int) -> simd_quatf {
        switch face {
        case 1: return simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0))
        case 6: return simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        case 2: return simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1))
        case 5: return simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(0, 0, 1))
        case 3: return simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        case 4: return simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        default: return simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0))
        }
    }

    /// Exact center height above y = 0 where the lowest point of a rotated rounded cube kisses the tabletop.
    /// Formula: y_support(q) = a * (|R10| + |R11| + |R12|) + r, where a = edgeLength / 2 - cornerRadius.
    public static func supportHeight(
        orientation q: simd_quatf,
        edgeLength: Float,
        cornerRadius: Float
    ) -> Float {
        let rot = simd_float3x3(q)
        let r10 = abs(rot.columns.0.y)
        let r11 = abs(rot.columns.1.y)
        let r12 = abs(rot.columns.2.y)
        let coreHalf = max(0, edgeLength * 0.5 - cornerRadius)
        return coreHalf * (r10 + r11 + r12) + cornerRadius
    }

    /// Volume-preserving non-uniform squash-and-stretch (sx * sy * sz == 1).
    public static func volumePreservingScale(sy: Float) -> SIMD3<Float> {
        let clamped = min(max(sy, 0.70), 1.26)
        let sxz = 1.0 / sqrt(clamped)
        return SIMD3<Float>(sxz, clamped, sxz)
    }
}
