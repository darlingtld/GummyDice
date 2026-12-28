import Foundation
import simd

/// Physical surface parameters differentiated per die material (Q4).
public struct MaterialPhysicsProfile: Sendable, Equatable {
    public let restitution: Float
    public let wallRestitution: Float
    public let dieRestitution: Float
    public let friction: Float
    public let rollingDrag: Float
    public let yawDrag: Float
    public let massScale: Float
    public let hasJellyWobble: Bool

    public static func profile(for material: DiceMaterialKind) -> MaterialPhysicsProfile {
        switch material {
        case .gummy:
            return MaterialPhysicsProfile(
                restitution: 0.54,
                wallRestitution: 0.60,
                dieRestitution: 0.58,
                friction: 0.52,
                rollingDrag: 0.955,
                yawDrag: 0.920,
                massScale: 0.85,
                hasJellyWobble: true
            )
        case .wood:
            return MaterialPhysicsProfile(
                restitution: 0.42,
                wallRestitution: 0.48,
                dieRestitution: 0.46,
                friction: 0.42,
                rollingDrag: 0.974,
                yawDrag: 0.940,
                massScale: 1.00,
                hasJellyWobble: false
            )
        case .porcelain:
            return MaterialPhysicsProfile(
                restitution: 0.45,
                wallRestitution: 0.54,
                dieRestitution: 0.52,
                friction: 0.26,
                rollingDrag: 0.986,
                yawDrag: 0.960,
                massScale: 1.30,
                hasJellyWobble: false
            )
        case .glass:
            return MaterialPhysicsProfile(
                restitution: 0.48,
                wallRestitution: 0.58,
                dieRestitution: 0.56,
                friction: 0.22,
                rollingDrag: 0.989,
                yawDrag: 0.965,
                massScale: 1.22,
                hasJellyWobble: false
            )
        case .metal:
            return MaterialPhysicsProfile(
                restitution: 0.24,
                wallRestitution: 0.34,
                dieRestitution: 0.32,
                friction: 0.38,
                rollingDrag: 0.964,
                yawDrag: 0.930,
                massScale: 2.00,
                hasJellyWobble: false
            )
        }
    }
}

/// Shape-specific launch and settling dynamics differentiated per die geometry (Q4).
public struct ShapePhysicsProfile: Sendable, Equatable {
    public let upwardBoost: Float
    public let spinBoost: Float
    public let restitutionMultiplier: Float
    public let rollingDragDelta: Float
    public let eulerCoinFlutter: Bool

    public static func profile(for kind: DieKind) -> ShapePhysicsProfile {
        switch kind {
        case .pips, .decision, .d8:
            return ShapePhysicsProfile(
                upwardBoost: 1.00,
                spinBoost: 1.00,
                restitutionMultiplier: 1.00,
                rollingDragDelta: 0.0,
                eulerCoinFlutter: false
            )
        case .coin:
            return ShapePhysicsProfile(
                upwardBoost: 1.48,
                spinBoost: 1.45,
                restitutionMultiplier: 0.85,
                rollingDragDelta: -0.005,
                eulerCoinFlutter: true
            )
        case .d4:
            return ShapePhysicsProfile(
                upwardBoost: 0.94,
                spinBoost: 0.96,
                restitutionMultiplier: 0.72,
                rollingDragDelta: -0.015,
                eulerCoinFlutter: false
            )
        case .d12:
            return ShapePhysicsProfile(
                upwardBoost: 1.02,
                spinBoost: 1.08,
                restitutionMultiplier: 1.04,
                rollingDragDelta: 0.008,
                eulerCoinFlutter: false
            )
        case .d20:
            return ShapePhysicsProfile(
                upwardBoost: 1.04,
                spinBoost: 1.12,
                restitutionMultiplier: 1.06,
                rollingDragDelta: 0.010,
                eulerCoinFlutter: false
            )
        }
    }
}

/// Shared analytical geometry for the 3D shallow concave tray/bowl (Q3 + Q7).
/// Both the physics simulator and the 3D lathe bowl mesh query these exact dimensions.
public struct BowlGeometry: Sendable, Equatable {
    /// Outer visible lip radius.
    public let outerRadius: Float
    /// Physical inner rim wall radius where dice rebound.
    public let innerRimRadius: Float
    /// Raised rim height above the bowl center floor (`y = 0`).
    public let rimHeight: Float
    /// Gentle parabolic concavity rise from center (`r = 0`) to `innerRimRadius`.
    public let floorConcavity: Float

    public static let standard = BowlGeometry(
        outerRadius: 0.0910,
        innerRimRadius: 0.0835,
        rimHeight: 0.0125,
        floorConcavity: 0.0022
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

    /// Floor surface height `y(r)` inside the concave bowl.
    public func floorHeight(atRadius r: Float) -> Float {
        let clamped = min(max(r, 0), innerRimRadius)
        let u = clamped / max(innerRimRadius, 1e-5)
        return floorConcavity * u * u
    }

    /// Inward radial gravity slope factor `dy/dr / r = 2 * floorConcavity / innerRimRadius^2`.
    public var radialSlopeFactor: Float {
        2.0 * floorConcavity / max(innerRimRadius * innerRimRadius, 1e-6)
    }
}
