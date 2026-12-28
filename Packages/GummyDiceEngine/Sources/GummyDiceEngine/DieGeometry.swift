import Foundation
import simd

/// Supported die geometries and face-mode kinds.
public enum DieKind: String, Sendable, CaseIterable, Identifiable {
    case pips
    case decision
    case coin
    case d4
    case d8
    case d12
    case d20

    public var id: String { rawValue }

    public var faceCount: Int {
        switch self {
        case .pips, .decision: return 6
        case .coin: return 2
        case .d4: return 4
        case .d8: return 8
        case .d12: return 12
        case .d20: return 20
        }
    }

    public var isCube: Bool {
        self == .pips || self == .decision
    }

    public var chipTitle: String {
        switch self {
        case .pips: return "点数"
        case .decision: return "决策"
        case .coin: return "硬币"
        case .d4: return "D4"
        case .d8: return "D8"
        case .d12: return "D12"
        case .d20: return "D20"
        }
    }
}

/// Single flat face of a die's visual sharp hull.
public struct DieFace: Sendable, Equatable {
    public let value: Int
    public let normal: SIMD3<Float>
    public let center: SIMD3<Float>
    /// Visual sharp hull polygon vertices in CCW order when viewed from outside (+normal).
    public let polygon: [SIMD3<Float>]
    /// For D4 only: vertex numbers corresponding 1:1 with `polygon`. Empty for other kinds.
    public let cornerLabels: [Int]

    public init(
        value: Int,
        normal: SIMD3<Float>,
        center: SIMD3<Float>,
        polygon: [SIMD3<Float>],
        cornerLabels: [Int] = []
    ) {
        self.value = value
        self.normal = normal
        self.center = center
        self.polygon = polygon
        self.cornerLabels = cornerLabels
    }
}

/// Pure-Swift convex-hull + sphere-rounding geometry powering physics, resting orientation, symmetry remap, and 3D mesh generation.
public struct DieGeometry: Sendable {
    public let kind: DieKind
    public let size: Float
    public let roundingRadius: Float
    public let coreVertices: [SIMD3<Float>]
    public let faces: [DieFace]
    public let boundingRadius: Float
    public let visualCircumradius: Float
    public let invInertia: Float

    /// Local D6 face normals in exact legacy order (+Y=1, -Y=6, +X=2, -X=5, +Z=3, -Z=4).
    private static let d6FaceOrder: [(value: Int, normal: SIMD3<Float>)] = [
        (1, SIMD3<Float>(0, 1, 0)),
        (6, SIMD3<Float>(0, -1, 0)),
        (2, SIMD3<Float>(1, 0, 0)),
        (5, SIMD3<Float>(-1, 0, 0)),
        (3, SIMD3<Float>(0, 0, 1)),
        (4, SIMD3<Float>(0, 0, -1)),
    ]

    /// The 8 vertices of the inner core box `[-1, +1]^3` in exact legacy order.
    private static let d6UnitCorners: [SIMD3<Float>] = [
        SIMD3<Float>(-1, -1, -1),
        SIMD3<Float>(-1, -1,  1),
        SIMD3<Float>(-1,  1, -1),
        SIMD3<Float>(-1,  1,  1),
        SIMD3<Float>( 1, -1, -1),
        SIMD3<Float>( 1, -1,  1),
        SIMD3<Float>( 1,  1, -1),
        SIMD3<Float>( 1,  1,  1),
    ]

    public static func make(
        kind: DieKind,
        edgeLength: Float,
        cornerRadius: Float
    ) -> DieGeometry {
        switch kind {
        case .pips, .decision:
            return makeCube(kind: kind, edgeLength: edgeLength, cornerRadius: cornerRadius)
        case .coin:
            return makeCoin(edgeLength: edgeLength)
        case .d4:
            return makeD4(edgeLength: edgeLength)
        case .d8:
            return makeD8(edgeLength: edgeLength)
        case .d12:
            return makeD12(edgeLength: edgeLength)
        case .d20:
            return makeD20(edgeLength: edgeLength)
        }
    }

    /// Core support offset `max_i(-(rot * v_i).y)`. D6 keeps exact legacy arithmetic.
    public func supportOffset(_ rot: simd_float3x3) -> Float {
        if kind.isCube {
            let coreHalf = max(0.001, size * 0.5 - roundingRadius)
            let rx = rot.columns.0 * coreHalf
            let ry = rot.columns.1 * coreHalf
            let rz = rot.columns.2 * coreHalf
            return abs(rx.y) + abs(ry.y) + abs(rz.y)
        }
        var maxNegY: Float = -.greatestFiniteMagnitude
        for v in coreVertices {
            let y = (rot * v).y
            if -y > maxNegY {
                maxNegY = -y
            }
        }
        return maxNegY
    }

    /// Center height above `y = 0` where the lowest point of the rotated die touches the tabletop.
    public func supportHeight(orientation q: simd_quatf) -> Float {
        if kind.isCube {
            return RoundedCubeMath.supportHeight(orientation: q, edgeLength: size, cornerRadius: roundingRadius)
        }
        return supportOffset(simd_float3x3(q)) + roundingRadius
    }

    /// Detects the resting outcome value and its alignment in `[-1, 1]` (`+1` = perfectly flat).
    public func restingValue(orientation q: simd_quatf) -> (value: Int, alignment: Float) {
        let rot = simd_float3x3(q)
        var bestValue = faces[0].value
        var bestAlignment: Float = -2.0
        let sign: Float = (kind == .d4) ? -1.0 : 1.0
        for face in faces {
            let worldN = rot * face.normal
            let alignment = sign * worldN.y
            if alignment > bestAlignment {
                bestAlignment = alignment
                bestValue = face.value
            }
        }
        return (bestValue, bestAlignment)
    }

    /// Returns a canonical quaternion placing `value` in its flat resting pose.
    public func restingOrientation(value: Int) -> simd_quatf {
        if kind.isCube {
            return RoundedCubeMath.targetFaceUpQuaternion(face: value)
        }
        guard let face = faces.first(where: { $0.value == value }) else {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }
        let target: SIMD3<Float> = (kind == .d4) ? SIMD3<Float>(0, -1, 0) : SIMD3<Float>(0, 1, 0)
        let n = simd_normalize(face.normal)
        let d = simd_dot(n, target)
        if d > 0.9999 {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0))
        }
        if d < -0.9999 {
            let candidate = simd_cross(n, SIMD3<Float>(1, 0, 0))
            let axis = simd_length_squared(candidate) > 1e-6
                ? simd_normalize(candidate)
                : simd_normalize(simd_cross(n, SIMD3<Float>(0, 0, 1)))
            return simd_quatf(angle: .pi, axis: axis)
        }
        return simd_normalize(simd_quatf(from: n, to: target))
    }

    /// Finds a proper symmetry rotation `Q_sym` of the die hull such that `Q_sym * n_desired == n_natural`.
    /// Right-multiplying `q * Q_sym` relabels `desired` onto `natural` without altering the 3D silhouette.
    public func symmetryRemap(from desired: Int, to natural: Int) -> simd_quatf {
        if desired == natural {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }
        if kind.isCube {
            let qDesiredUp = RoundedCubeMath.targetFaceUpQuaternion(face: desired)
            let qNaturalUp = RoundedCubeMath.targetFaceUpQuaternion(face: natural)
            return qNaturalUp.inverse * qDesiredUp
        }
        guard let desFace = faces.first(where: { $0.value == desired }),
              let natFace = faces.first(where: { $0.value == natural }),
              let desCorner = desFace.polygon.first else {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }

        let nDes = simd_normalize(desFace.normal)
        let tDes = simd_normalize(desCorner - desFace.center)
        let bDes = simd_normalize(simd_cross(nDes, tDes))
        let fDesT = simd_float3x3(columns: (tDes, bDes, nDes)).transpose

        let nNat = simd_normalize(natFace.normal)
        let tolSq = (1e-4 * size) * (1e-4 * size)

        for natCorner in natFace.polygon {
            let tNat = simd_normalize(natCorner - natFace.center)
            let bNat = simd_normalize(simd_cross(nNat, tNat))
            let fNat = simd_float3x3(columns: (tNat, bNat, nNat))
            let rot = fNat * fDesT

            var allMatch = true
            for v in coreVertices {
                let rv = rot * v
                var found = false
                for target in coreVertices {
                    if simd_distance_squared(rv, target) <= tolSq {
                        found = true
                        break
                    }
                }
                if !found {
                    allMatch = false
                    break
                }
            }
            if allMatch {
                return simd_normalize(simd_quatf(rot))
            }
        }
        return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    // MARK: - Builders

    private static func makeCube(kind: DieKind, edgeLength: Float, cornerRadius: Float) -> DieGeometry {
        let coreHalf = max(0.001, edgeLength * 0.5 - cornerRadius)
        let half = edgeLength * 0.5
        let coreVertices = d6UnitCorners.map { $0 * coreHalf }
        let sharpCorners = d6UnitCorners.map { $0 * half }

        let faces: [DieFace] = d6FaceOrder.map { item in
            let n = item.normal
            let faceCorners = sharpCorners.filter { simd_dot($0, n) > half * 0.5 }
            let center = n * half
            let sorted = sortCCW(vertices: faceCorners, center: center, normal: n)
            return DieFace(value: item.value, normal: n, center: center, polygon: sorted)
        }

        let boundingRadius = MultiDiceLayout.boundingRadius(edgeLength: edgeLength)
        return DieGeometry(
            kind: kind,
            size: edgeLength,
            roundingRadius: cornerRadius,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: boundingRadius,
            visualCircumradius: half * sqrt(3),
            invInertia: 6.0 / (edgeLength * edgeLength)
        )
    }

    private static func makeCoin(edgeLength: Float) -> DieGeometry {
        let radius = 0.6 * edgeLength
        let halfHeight = 0.07 * edgeLength
        let rounding = 0.035 * edgeLength
        let coreRadius = radius - rounding
        let coreHalfHeight = halfHeight - rounding
        let segments = 32

        var coreVertices: [SIMD3<Float>] = []
        coreVertices.reserveCapacity(segments * 2)
        var topRim: [SIMD3<Float>] = []
        var bottomRim: [SIMD3<Float>] = []
        topRim.reserveCapacity(segments)
        bottomRim.reserveCapacity(segments)

        for i in 0..<segments {
            let angle = (Float(i) / Float(segments)) * (2.0 * .pi)
            let c = cos(angle)
            let s = sin(angle)
            coreVertices.append(SIMD3<Float>(coreRadius * c, coreHalfHeight, coreRadius * s))
            coreVertices.append(SIMD3<Float>(coreRadius * c, -coreHalfHeight, coreRadius * s))
            topRim.append(SIMD3<Float>(radius * c, halfHeight, radius * s))
            bottomRim.append(SIMD3<Float>(radius * c, -halfHeight, radius * s))
        }

        let topCenter = SIMD3<Float>(0, halfHeight, 0)
        let bottomCenter = SIMD3<Float>(0, -halfHeight, 0)
        let topPoly = sortCCW(vertices: topRim, center: topCenter, normal: SIMD3<Float>(0, 1, 0))
        let bottomPoly = sortCCW(vertices: bottomRim, center: bottomCenter, normal: SIMD3<Float>(0, -1, 0))

        let faces = [
            DieFace(value: 1, normal: SIMD3<Float>(0, 1, 0), center: topCenter, polygon: topPoly),
            DieFace(value: 2, normal: SIMD3<Float>(0, -1, 0), center: bottomCenter, polygon: bottomPoly),
        ]

        let bounding = hypot(radius, halfHeight)
        return DieGeometry(
            kind: .coin,
            size: edgeLength,
            roundingRadius: rounding,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: bounding,
            visualCircumradius: radius,
            invInertia: 4.0 / (radius * radius)
        )
    }

    private static func makeD4(edgeLength: Float) -> DieGeometry {
        let rVis = 0.68 * edgeLength
        let rounding = 0.015 * edgeLength
        let dirs: [SIMD3<Float>] = [
            simd_normalize(SIMD3<Float>( 1,  1,  1)),
            simd_normalize(SIMD3<Float>( 1, -1, -1)),
            simd_normalize(SIMD3<Float>(-1,  1, -1)),
            simd_normalize(SIMD3<Float>(-1, -1,  1)),
        ]
        let coreVertices = dirs.map { $0 * (rVis - rounding) }
        let sharpVertices = dirs.map { $0 * rVis }

        var faces: [DieFace] = []
        faces.reserveCapacity(4)
        for oppositeIdx in 0..<4 {
            let n = -dirs[oppositeIdx]
            let tagged: [(pos: SIMD3<Float>, label: Int)] = (0..<4)
                .filter { $0 != oppositeIdx }
                .map { (sharpVertices[$0], $0 + 1) }
            let center = tagged.reduce(SIMD3<Float>.zero) { $0 + $1.pos } / 3.0
            let sorted = sortTaggedCCW(items: tagged, center: center, normal: n)
            faces.append(DieFace(
                value: oppositeIdx + 1,
                normal: n,
                center: center,
                polygon: sorted.map(\.pos),
                cornerLabels: sorted.map(\.label)
            ))
        }

        // Exact solid regular tetrahedron inertia: I = (2/15) m R^2 -> invI = 7.5 / R^2
        return DieGeometry(
            kind: .d4,
            size: edgeLength,
            roundingRadius: rounding,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: rVis,
            visualCircumradius: rVis,
            invInertia: 7.5 / (rVis * rVis)
        )
    }

    private static func makeD8(edgeLength: Float) -> DieGeometry {
        let rVis = 0.66 * edgeLength
        let rounding = 0.015 * edgeLength
        let dirs: [SIMD3<Float>] = [
            SIMD3<Float>( 1,  0,  0),
            SIMD3<Float>(-1,  0,  0),
            SIMD3<Float>( 0,  1,  0),
            SIMD3<Float>( 0, -1,  0),
            SIMD3<Float>( 0,  0,  1),
            SIMD3<Float>( 0,  0, -1),
        ]
        let coreVertices = dirs.map { $0 * (rVis - rounding) }
        let sharpVertices = dirs.map { $0 * rVis }

        var rawFaces: [(normal: SIMD3<Float>, center: SIMD3<Float>, polygon: [SIMD3<Float>])] = []
        for sx in [0, 1] {
            for sy in [2, 3] {
                for sz in [4, 5] {
                    let verts = [sharpVertices[sx], sharpVertices[sy], sharpVertices[sz]]
                    let center = (verts[0] + verts[1] + verts[2]) / 3.0
                    let normal = simd_normalize(center)
                    let poly = sortCCW(vertices: verts, center: center, normal: normal)
                    rawFaces.append((normal, center, poly))
                }
            }
        }

        let faces = assignOppositePairValues(rawFaces: rawFaces)
        // Exact solid regular octahedron inertia: I = (1/5) m R^2 -> invI = 5.0 / R^2
        return DieGeometry(
            kind: .d8,
            size: edgeLength,
            roundingRadius: rounding,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: rVis,
            visualCircumradius: rVis,
            invInertia: 5.0 / (rVis * rVis)
        )
    }

    private static func unitIcosahedronVertices() -> [SIMD3<Float>] {
        let phi: Float = (1.0 + sqrt(5.0)) * 0.5
        let raw: [SIMD3<Float>] = [
            SIMD3<Float>( 0,  1,  phi), SIMD3<Float>( 0, -1,  phi),
            SIMD3<Float>( 0,  1, -phi), SIMD3<Float>( 0, -1, -phi),
            SIMD3<Float>( 1,  phi,  0), SIMD3<Float>(-1,  phi,  0),
            SIMD3<Float>( 1, -phi,  0), SIMD3<Float>(-1, -phi,  0),
            SIMD3<Float>( phi,  0,  1), SIMD3<Float>(-phi,  0,  1),
            SIMD3<Float>( phi,  0, -1), SIMD3<Float>(-phi,  0, -1),
        ]
        return raw.map { simd_normalize($0) }
    }

    private static func unitIcosahedronTriangles(from verts: [SIMD3<Float>]) -> [(Int, Int, Int)] {
        // Edge length on unit sphere is the minimum pairwise distance among the 12 vertices
        var minDist: Float = .greatestFiniteMagnitude
        for i in 0..<verts.count {
            for j in (i + 1)..<verts.count {
                let d = simd_distance(verts[i], verts[j])
                if d < minDist { minDist = d }
            }
        }
        let tol: Float = 1e-3
        var tris: [(Int, Int, Int)] = []
        tris.reserveCapacity(20)
        for i in 0..<verts.count {
            for j in (i + 1)..<verts.count where abs(simd_distance(verts[i], verts[j]) - minDist) < tol {
                for k in (j + 1)..<verts.count
                    where abs(simd_distance(verts[i], verts[k]) - minDist) < tol
                       && abs(simd_distance(verts[j], verts[k]) - minDist) < tol {
                    tris.append((i, j, k))
                }
            }
        }
        return tris
    }

    private static func makeD20(edgeLength: Float) -> DieGeometry {
        let rVis = 0.66 * edgeLength
        let rounding = 0.015 * edgeLength
        let dirs = unitIcosahedronVertices()
        let coreVertices = dirs.map { $0 * (rVis - rounding) }
        let sharpVertices = dirs.map { $0 * rVis }
        let tris = unitIcosahedronTriangles(from: dirs)

        let rawFaces: [(normal: SIMD3<Float>, center: SIMD3<Float>, polygon: [SIMD3<Float>])] = tris.map { (i, j, k) in
            let verts = [sharpVertices[i], sharpVertices[j], sharpVertices[k]]
            let center = (verts[0] + verts[1] + verts[2]) / 3.0
            let normal = simd_normalize(center)
            let poly = sortCCW(vertices: verts, center: center, normal: normal)
            return (normal, center, poly)
        }

        let faces = assignOppositePairValues(rawFaces: rawFaces)
        // Exact solid regular icosahedron inertia: I ≈ 0.30 m R^2 -> invI = 3.3 / R^2
        return DieGeometry(
            kind: .d20,
            size: edgeLength,
            roundingRadius: rounding,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: rVis,
            visualCircumradius: rVis,
            invInertia: 3.3 / (rVis * rVis)
        )
    }

    private static func makeD12(edgeLength: Float) -> DieGeometry {
        let rVis = 0.66 * edgeLength
        let rounding = 0.015 * edgeLength
        let icoVerts = unitIcosahedronVertices()
        let icoTris = unitIcosahedronTriangles(from: icoVerts)

        // Dodecahedron's 20 vertices are the 20 normalized face-center directions of the icosahedron
        let dirs: [SIMD3<Float>] = icoTris.map { (i, j, k) in
            simd_normalize(icoVerts[i] + icoVerts[j] + icoVerts[k])
        }
        let coreVertices = dirs.map { $0 * (rVis - rounding) }
        let sharpVertices = dirs.map { $0 * rVis }

        // Dodecahedron's 12 face normals are the 12 icosahedron vertex directions
        let rawFaces: [(normal: SIMD3<Float>, center: SIMD3<Float>, polygon: [SIMD3<Float>])] = icoVerts.map { faceNormal in
            let indexed = dirs.enumerated().sorted { simd_dot($0.element, faceNormal) > simd_dot($1.element, faceNormal) }
            let five = indexed.prefix(5).map { sharpVertices[$0.offset] }
            let center = five.reduce(SIMD3<Float>.zero, +) / 5.0
            let poly = sortCCW(vertices: five, center: center, normal: faceNormal)
            return (faceNormal, center, poly)
        }

        let faces = assignOppositePairValues(rawFaces: rawFaces)
        // Exact solid regular dodecahedron inertia: I ≈ 0.30 m R^2 -> invI = 3.3 / R^2
        return DieGeometry(
            kind: .d12,
            size: edgeLength,
            roundingRadius: rounding,
            coreVertices: coreVertices,
            faces: faces,
            boundingRadius: rVis,
            visualCircumradius: rVis,
            invInertia: 3.3 / (rVis * rVis)
        )
    }

    // MARK: - Helpers

    private static func sortCCW(
        vertices: [SIMD3<Float>],
        center: SIMD3<Float>,
        normal: SIMD3<Float>
    ) -> [SIMD3<Float>] {
        guard let first = vertices.first else { return vertices }
        let n = simd_normalize(normal)
        let vAxis = simd_normalize(first - center)
        let uAxis = simd_normalize(simd_cross(vAxis, n))
        return vertices.sorted { a, b in
            let da = a - center
            let db = b - center
            // Right-handed (u, v, n) with u × v == n -> CCW from +n has increasing atan2(v, u)?
            // Check: u = vAxis × n => u × vAxis = (vAxis × n) × vAxis = n. So (u, vAxis, n) is right-handed!
            let angA = atan2(simd_dot(da, vAxis), simd_dot(da, uAxis))
            let angB = atan2(simd_dot(db, vAxis), simd_dot(db, uAxis))
            return angA < angB
        }
    }

    private static func sortTaggedCCW(
        items: [(pos: SIMD3<Float>, label: Int)],
        center: SIMD3<Float>,
        normal: SIMD3<Float>
    ) -> [(pos: SIMD3<Float>, label: Int)] {
        guard let first = items.first else { return items }
        let n = simd_normalize(normal)
        let vAxis = simd_normalize(first.pos - center)
        let uAxis = simd_normalize(simd_cross(vAxis, n))
        return items.sorted { a, b in
            let da = a.pos - center
            let db = b.pos - center
            let angA = atan2(simd_dot(da, vAxis), simd_dot(da, uAxis))
            let angB = atan2(simd_dot(db, vAxis), simd_dot(db, uAxis))
            return angA < angB
        }
    }

    private static func assignOppositePairValues(
        rawFaces: [(normal: SIMD3<Float>, center: SIMD3<Float>, polygon: [SIMD3<Float>])]
    ) -> [DieFace] {
        let sorted = rawFaces.sorted { a, b in
            if abs(a.normal.y - b.normal.y) > 1e-4 {
                return a.normal.y > b.normal.y
            }
            return atan2(a.normal.z, a.normal.x) < atan2(b.normal.z, b.normal.x)
        }
        let n = sorted.count
        var assigned = Array<Int?>(repeating: nil, count: n)
        var nextLow = 1

        for i in 0..<n where assigned[i] == nil {
            assigned[i] = nextLow
            var bestOpp = -1
            var bestDot: Float = 2.0
            for j in (i + 1)..<n where assigned[j] == nil {
                let d = simd_dot(sorted[i].normal, sorted[j].normal)
                if d < bestDot {
                    bestDot = d
                    bestOpp = j
                }
            }
            if bestOpp >= 0 {
                assigned[bestOpp] = n + 1 - nextLow
            }
            nextLow += 1
        }

        return (0..<n).map { i in
            DieFace(
                value: assigned[i] ?? (i + 1),
                normal: sorted[i].normal,
                center: sorted[i].center,
                polygon: sorted[i].polygon
            )
        }
    }
}
