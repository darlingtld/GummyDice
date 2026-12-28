import Foundation
import simd

/// Real-world calibrated physical surface parameters differentiated per die material.
public struct MaterialPhysicsProfile: Sendable, Equatable {
    public let restitution: Float
    public let wallRestitution: Float
    public let dieRestitution: Float
    public let friction: Float
    public let linearDamping: Float
    public let angularDamping: Float
    public let massScale: Float
    public let hasJellyWobble: Bool

    public static func profile(for material: DiceMaterialKind) -> MaterialPhysicsProfile {
        switch material {
        case .gummy:
            return MaterialPhysicsProfile(
                restitution: 0.50,
                wallRestitution: 0.56,
                dieRestitution: 0.54,
                friction: 0.62,
                linearDamping: 0.35,
                angularDamping: 0.45,
                massScale: 0.82,
                hasJellyWobble: true
            )
        case .wood:
            return MaterialPhysicsProfile(
                restitution: 0.38,
                wallRestitution: 0.44,
                dieRestitution: 0.42,
                friction: 0.44,
                linearDamping: 0.28,
                angularDamping: 0.35,
                massScale: 1.00,
                hasJellyWobble: false
            )
        case .porcelain:
            return MaterialPhysicsProfile(
                restitution: 0.42,
                wallRestitution: 0.50,
                dieRestitution: 0.48,
                friction: 0.32,
                linearDamping: 0.22,
                angularDamping: 0.28,
                massScale: 1.32,
                hasJellyWobble: false
            )
        case .glass:
            return MaterialPhysicsProfile(
                restitution: 0.46,
                wallRestitution: 0.54,
                dieRestitution: 0.52,
                friction: 0.28,
                linearDamping: 0.20,
                angularDamping: 0.25,
                massScale: 1.24,
                hasJellyWobble: false
            )
        case .metal:
            return MaterialPhysicsProfile(
                restitution: 0.20,
                wallRestitution: 0.28,
                dieRestitution: 0.26,
                friction: 0.46,
                linearDamping: 0.32,
                angularDamping: 0.40,
                massScale: 2.20,
                hasJellyWobble: false
            )
        }
    }
}

/// Shape-specific launch and settling dynamics differentiated per die geometry.
public struct ShapePhysicsProfile: Sendable, Equatable {
    public let upwardBoost: Float
    public let spinBoost: Float
    public let restitutionMultiplier: Float
    public let eulerCoinFlutter: Bool

    public static func profile(for kind: DieKind) -> ShapePhysicsProfile {
        switch kind {
        case .pips, .decision, .d8:
            return ShapePhysicsProfile(
                upwardBoost: 1.00,
                spinBoost: 1.00,
                restitutionMultiplier: 1.00,
                eulerCoinFlutter: false
            )
        case .coin:
            return ShapePhysicsProfile(
                upwardBoost: 1.38,
                spinBoost: 1.35,
                restitutionMultiplier: 0.80,
                eulerCoinFlutter: true
            )
        case .d4:
            return ShapePhysicsProfile(
                upwardBoost: 0.94,
                spinBoost: 0.95,
                restitutionMultiplier: 0.74,
                eulerCoinFlutter: false
            )
        case .d12:
            return ShapePhysicsProfile(
                upwardBoost: 1.02,
                spinBoost: 1.06,
                restitutionMultiplier: 1.04,
                eulerCoinFlutter: false
            )
        case .d20:
            return ShapePhysicsProfile(
                upwardBoost: 1.04,
                spinBoost: 1.10,
                restitutionMultiplier: 1.05,
                eulerCoinFlutter: false
            )
        }
    }
}

/// Shared analytical geometry for the 3D shallow flat-floor dice tray with raised beveled rim.
/// A flat tray floor (`floorConcavity == 0`) eliminates artificial center-ward drift so dice stop naturally where friction halts them.
public struct BowlGeometry: Sendable, Equatable {
    /// Outer visible lip radius.
    public let outerRadius: Float
    /// Physical inner rim wall radius where dice rebound.
    public let innerRimRadius: Float
    /// Raised rim height above the flat tray floor (`y = 0`).
    public let rimHeight: Float
    /// Floor concavity rise from center to `innerRimRadius` (`0` = authentic flat tabletop tray).
    public let floorConcavity: Float

    public static let standard = BowlGeometry(
        outerRadius: 0.0910,
        innerRimRadius: 0.0835,
        rimHeight: 0.0125,
        floorConcavity: 0.0
    )

    public init(
        outerRadius: Float,
        innerRimRadius: Float,
        rimHeight: Float,
        floorConcavity: Float
    ) {
        self.outerRadius = outerRadius
        self.innerRimRadius = innerRimRadius
        self.rimHeight = rimHeight
        self.floorConcavity = floorConcavity
    }

    /// Floor surface height `y(r)` inside the tray (`0` for a flat tray).
    public func floorHeight(atRadius r: Float) -> Float {
        guard floorConcavity > 0 else { return 0 }
        let clamped = min(max(r, 0), innerRimRadius)
        let u = clamped / max(innerRimRadius, 1e-5)
        return floorConcavity * u * u
    }
}
