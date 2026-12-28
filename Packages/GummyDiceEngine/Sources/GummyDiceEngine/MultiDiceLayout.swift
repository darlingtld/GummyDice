import Foundation
import simd

/// Per-die size and home position for a 1-, 2- or 3-dice throw.
public struct DiceLayout: Sendable, Equatable {
    public let edgeLength: Float
    public let cornerRadius: Float
    public let maxSwayFraction: Float
    /// Home XZ position of each die on the dish; each die's physics sways around its own home.
    public let homeOffsets: [SIMD2<Float>]
}

/// Lays out multiple dice so they can never interpenetrate: each die stays within `maxSwayFraction × edgeLength`
/// of its home, so homes spaced by `clearanceDistance` keep the dice apart in every pose.
public enum MultiDiceLayout {
    public static let supportedCounts: ClosedRange<Int> = 1...3
    public static let baseEdgeLength: Float = 0.06
    /// Upper bound of the horizontal sway radius the physics engine allows, as a fraction of edge length.
    public static let maxSwayFraction: Float = 0.36
    /// Rounded-corner radius as a fraction of edge length.
    public static let cornerFraction: Float = 0.25

    /// Radius of the smallest sphere enclosing a rounded cube in any orientation.
    public static func boundingRadius(edgeLength: Float) -> Float {
        let cornerRadius = edgeLength * cornerFraction
        let coreHalf = edgeLength * 0.5 - cornerRadius
        return coreHalf * sqrt(3) + cornerRadius
    }

    /// Minimum home-to-home distance that rules out any contact between two swaying dice.
    public static func clearanceDistance(edgeLength: Float, swayFraction: Float = maxSwayFraction) -> Float {
        2 * (boundingRadius(edgeLength: edgeLength) + swayFraction * edgeLength)
    }

    public static func layout(count: Int) -> DiceLayout {
        let n = min(max(count, supportedCounts.lowerBound), supportedCounts.upperBound)
        let scale: Float
        let sway: Float
        switch n {
        case 1:
            scale = 1.0
            sway = maxSwayFraction
        case 2:
            scale = 0.68
            sway = 0.20
        default:
            scale = 0.58
            sway = 0.18
        }
        let edge = baseEdgeLength * scale
        // 3% safety margin over the exact clearance bound
        let spacing = clearanceDistance(edgeLength: edge, swayFraction: sway) * 1.03

        let offsets: [SIMD2<Float>]
        switch n {
        case 1:
            offsets = [.zero]
        case 2:
            // Portrait-friendly diagonal so both dice stay well inside narrow iPhone width
            let half = spacing * 0.5
            let angle: Float = 52.0 * .pi / 180.0
            let dx = half * cos(angle)
            let dz = half * sin(angle)
            offsets = [SIMD2<Float>(-dx, -dz), SIMD2<Float>(dx, dz)]
        default:
            // Equilateral triangle: one die at the back (top of screen), two in front
            let circumradius = spacing / sqrt(3)
            offsets = [
                SIMD2<Float>(0, -circumradius),
                SIMD2<Float>(-circumradius * 0.866_025_4, circumradius * 0.5),
                SIMD2<Float>(circumradius * 0.866_025_4, circumradius * 0.5),
            ]
        }
        return DiceLayout(
            edgeLength: edge,
            cornerRadius: edge * cornerFraction,
            maxSwayFraction: sway,
            homeOffsets: offsets
        )
    }
}
