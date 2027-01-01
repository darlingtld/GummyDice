import Combine
import GummyDiceEngine
import Observation
import RealityKit
import SwiftUI
import UIKit

/// 4-level tabletop-grounded Entity rig preventing clipping during volume-preserving squash-and-stretch.
@MainActor
final class GummyDiceEntityRig {
    let rootXZ = Entity()
    let squashPivot = Entity() // Anchored at y = 0 (tabletop contact)
    let liftNode = Entity()    // Y = y_support(q) + extraLift
    let rotNode = Entity()     // 3D orientation

    let shellEntity: ModelEntity
    let coreEntity: ModelEntity
    var faceEntities: [Int: ModelEntity] = [:]
    private var facePolygons2D: [Int: [CGPoint]] = [:]

    let geometry: DieGeometry
    /// Home XZ position on the dish; physics poses are relative to it.
    let homeOffset: SIMD2<Float>
    private var faceContentKey: String?
    private var currentTheme: DiceFlavorTheme
    private var highlightedTopFace: Int?
    private var normalFaceTextures: [Int: TextureResource] = [:]
    private var highlightedFaceTextures: [Int: TextureResource] = [:]

    private var supportsTopFaceHighlight: Bool {
        geometry.kind == .d8 || geometry.kind == .d12 || geometry.kind == .d20
    }

    init(
        geometry: DieGeometry,
        homeOffset: SIMD2<Float>,
        theme: DiceFlavorTheme,
        isDarkMode: Bool,
        decisionFaces: [String]
    ) {
        self.geometry = geometry
        self.homeOffset = homeOffset
        self.currentTheme = theme

        let shellMesh = Self.makeShellMesh(for: geometry)
        let coreMesh = Self.makeCoreMesh(for: geometry)

        self.shellEntity = ModelEntity(mesh: shellMesh)
        self.shellEntity.name = "GummyDiceShell"
        self.shellEntity.components.set(GroundingShadowComponent(castsShadow: true))
        self.shellEntity.components.set(InputTargetComponent())
        self.shellEntity.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(repeating: geometry.boundingRadius * 2.0))]))

        self.coreEntity = ModelEntity(mesh: coreMesh)
        self.coreEntity.name = "GummyDiceCore"

        rootXZ.addChild(squashPivot)
        squashPivot.addChild(liftNode)
        liftNode.addChild(rotNode)
        rotNode.addChild(coreEntity)
        rotNode.addChild(shellEntity)

        buildFaceOverlays()
        applyTheme(theme, isDarkMode: isDarkMode, decisionFaces: decisionFaces)
    }

    private static func makeShellMesh(for geometry: DieGeometry) -> MeshResource {
        let s = geometry.size
        switch geometry.kind {
        case .pips, .decision:
            return MeshResource.generateBox(size: s, cornerRadius: geometry.roundingRadius)
        case .coin:
            return MeshResource.generateCylinder(height: 0.14 * s, radius: 0.6 * s)
        case .d4, .d8, .d12, .d20:
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var indices: [UInt32] = []
            for face in geometry.faces {
                guard face.polygon.count >= 3, let firstCorner = face.polygon.first else { continue }
                let n = simd_normalize(face.normal)
                let vAxis = simd_normalize(firstCorner - face.center)
                let uAxis = simd_normalize(simd_cross(vAxis, n))
                let halfSpan = max(simd_length(firstCorner - face.center), 1e-5)

                let baseIndex = UInt32(positions.count)
                for p in face.polygon {
                    positions.append(p)
                    normals.append(n)
                    let d = p - face.center
                    let u = 0.5 + 0.5 * (simd_dot(d, uAxis) / halfSpan)
                    let v = 0.5 + 0.5 * (simd_dot(d, vAxis) / halfSpan)
                    uvs.append(SIMD2<Float>(u, v))
                }
                for i in 1..<(face.polygon.count - 1) {
                    indices.append(baseIndex)
                    indices.append(baseIndex + UInt32(i))
                    indices.append(baseIndex + UInt32(i + 1))
                }
            }
            var descriptor = MeshDescriptor(name: "die_\(geometry.kind.rawValue)")
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.normals = MeshBuffers.Normals(normals)
            descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
            descriptor.primitives = .triangles(indices)
            return (try? MeshResource.generate(from: [descriptor]))
                ?? MeshResource.generateSphere(radius: 0.8 * geometry.visualCircumradius)
        }
    }

    private static func makeCoreMesh(for geometry: DieGeometry) -> MeshResource {
        let s = geometry.size
        switch geometry.kind {
        case .pips, .decision:
            return MeshResource.generateBox(size: s * 0.48, cornerRadius: geometry.roundingRadius * 0.48)
        case .coin:
            return MeshResource.generateCylinder(height: 0.05 * s, radius: 0.3 * s)
        case .d4, .d8, .d12, .d20:
            return MeshResource.generateSphere(radius: 0.35 * geometry.visualCircumradius)
        }
    }

    private func buildFaceOverlays() {
        let s = geometry.size
        switch geometry.kind {
        case .pips, .decision:
            // Right-handed basis where u × v == n, matching RoundedCubeMath (+Y=1, -Y=6, +X=2, -X=5, +Z=3, -Z=4)
            let bases: [(face: Int, n: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)] = [
                (1, [0, 1, 0], [1, 0, 0], [0, 0, -1]),
                (6, [0, -1, 0], [1, 0, 0], [0, 0, 1]),
                (2, [1, 0, 0], [0, 0, -1], [0, 1, 0]),
                (5, [-1, 0, 0], [0, 0, 1], [0, 1, 0]),
                (3, [0, 0, 1], [1, 0, 0], [0, 1, 0]),
                (4, [0, 0, -1], [-1, 0, 0], [0, 1, 0]),
            ]
            let planeSize = s * 0.76
            let half = s * 0.5
            let planeMesh = MeshResource.generatePlane(width: planeSize, height: planeSize)
            for b in bases {
                let entity = ModelEntity(mesh: planeMesh)
                let basis = simd_float3x3(columns: (b.u, b.v, b.n))
                entity.orientation = simd_quatf(basis)
                entity.position = b.n * (half + 0.00045)
                rotNode.addChild(entity)
                faceEntities[b.face] = entity
            }

        case .coin:
            let discSize = 1.12 * s
            let halfHeight = 0.07 * s
            let discMesh = MeshResource.generatePlane(width: discSize, height: discSize)
            let caps: [(face: Int, n: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)] = [
                (1, [0, 1, 0], [1, 0, 0], [0, 0, -1]),
                (2, [0, -1, 0], [-1, 0, 0], [0, 0, -1]),
            ]
            for cap in caps {
                let entity = ModelEntity(mesh: discMesh)
                let basis = simd_float3x3(columns: (cap.u, cap.v, cap.n))
                entity.orientation = simd_quatf(basis)
                entity.position = cap.n * (halfHeight + 0.00045)
                rotNode.addChild(entity)
                faceEntities[cap.face] = entity
            }

        case .d4, .d8, .d12, .d20:
            for face in geometry.faces {
                guard let firstCorner = face.polygon.first else { continue }
                let n = simd_normalize(face.normal)
                let v = simd_normalize(firstCorner - face.center)
                let u = simd_normalize(simd_cross(v, n))
                let halfSpan = simd_length(firstCorner - face.center)
                let planeSize = 2.0 * halfSpan
                let planeMesh = MeshResource.generatePlane(width: planeSize, height: planeSize)
                let entity = ModelEntity(mesh: planeMesh)
                let basis = simd_float3x3(columns: (u, v, n))
                entity.orientation = simd_quatf(basis)
                entity.position = face.center + n * 0.00055
                rotNode.addChild(entity)
                faceEntities[face.value] = entity

                // Map polygon corners into 512x512 UIKit coordinates (+u -> +x, +v -> -y)
                let mid: CGFloat = 256.0
                facePolygons2D[face.value] = face.polygon.map { p in
                    let delta = p - face.center
                    let nx = CGFloat(simd_dot(delta, u) / max(halfSpan, 1e-5))
                    let ny = CGFloat(simd_dot(delta, v) / max(halfSpan, 1e-5))
                    return CGPoint(x: mid + nx * mid, y: mid - ny * mid)
                }
            }
        }
    }

    func applyTheme(_ theme: DiceFlavorTheme, isDarkMode: Bool, coreBoost: Float = 0, decisionFaces: [String] = DecisionFacePreset.foodFaces) {
        self.currentTheme = theme
        var shellMat = PhysicallyBasedMaterial()
        shellMat.metallic = .init(floatLiteral: 0.0)
        shellMat.blending = .opaque

        switch theme.materialKind {
        case .wood:
            if let grainTex = try? KawaiiFaceTextureFactory.makeWoodGrainTexture() {
                shellMat.baseColor = .init(tint: .white, texture: .init(grainTex))
            } else {
                shellMat.baseColor = .init(tint: theme.shellColor.uiColor)
            }
            shellMat.roughness = .init(floatLiteral: 0.44)
            shellMat.clearcoat = .init(floatLiteral: 0.22)
            shellMat.clearcoatRoughness = .init(floatLiteral: 0.32)
            shellMat.emissiveColor = .init(color: theme.shellColor.uiColor)
            shellMat.emissiveIntensity = (isDarkMode ? 0.18 : 0.10) + coreBoost * 0.25

        case .gummy:
            shellMat.baseColor = .init(tint: theme.shellColor.uiColor)
            shellMat.roughness = .init(floatLiteral: 0.14)
            shellMat.clearcoat = .init(floatLiteral: 1.0)
            shellMat.clearcoatRoughness = .init(floatLiteral: 0.04)
            shellMat.sheen = .init(tint: .white)
            shellMat.emissiveColor = .init(color: theme.shellColor.uiColor)
            shellMat.emissiveIntensity = (isDarkMode ? 0.42 : 0.36) + coreBoost * 0.45

        case .porcelain:
            shellMat.baseColor = .init(tint: theme.shellColor.uiColor)
            shellMat.roughness = .init(floatLiteral: 0.08)
            shellMat.clearcoat = .init(floatLiteral: 1.0)
            shellMat.clearcoatRoughness = .init(floatLiteral: 0.02)
            shellMat.emissiveColor = .init(color: theme.shellColor.uiColor)
            shellMat.emissiveIntensity = (isDarkMode ? 0.10 : 0.04) + coreBoost * 0.20

        case .glass:
            shellMat.baseColor = .init(tint: theme.shellColor.uiColor)
            shellMat.roughness = .init(floatLiteral: 0.05)
            shellMat.clearcoat = .init(floatLiteral: 1.0)
            shellMat.clearcoatRoughness = .init(floatLiteral: 0.02)
            shellMat.blending = .transparent(opacity: .init(floatLiteral: 0.68))
            shellMat.emissiveColor = .init(color: theme.shellColor.uiColor)
            shellMat.emissiveIntensity = 0.25 + coreBoost * 0.30

        case .metal:
            shellMat.baseColor = .init(tint: theme.shellColor.uiColor)
            shellMat.metallic = .init(floatLiteral: 0.85)
            shellMat.roughness = .init(floatLiteral: 0.28)
            shellMat.clearcoat = .init(floatLiteral: 0.30)
            shellMat.emissiveColor = .init(color: theme.shellColor.uiColor)
            shellMat.emissiveIntensity = 0.12 + coreBoost * 0.25
        }
        shellEntity.model?.materials = [shellMat]

        if theme.materialKind == .glass {
            var coreMat = PhysicallyBasedMaterial()
            coreMat.baseColor = .init(tint: theme.innerCoreColor.uiColor)
            coreMat.roughness = .init(floatLiteral: 0.20)
            coreMat.emissiveColor = .init(color: theme.innerCoreColor.uiColor)
            coreMat.emissiveIntensity = 0.80 + coreBoost
            coreEntity.model?.materials = [coreMat]
            coreEntity.isEnabled = true
        } else {
            coreEntity.isEnabled = false
        }

        let newContentKey = "\(theme.id)|\(geometry.kind.rawValue)|\(decisionFaces.joined(separator: "|"))"
        guard faceContentKey != newContentKey else { return }
        faceContentKey = newContentKey
        normalFaceTextures.removeAll(keepingCapacity: true)
        highlightedFaceTextures.removeAll(keepingCapacity: true)

        for face in geometry.faces {
            guard faceEntities[face.value] != nil else { continue }
            let texture: TextureResource?
            switch geometry.kind {
            case .pips:
                texture = try? KawaiiFaceTextureFactory.makeTexture(face: face.value, theme: theme)
            case .decision:
                let idx = max(0, min(decisionFaces.count - 1, face.value - 1))
                let text = idx < decisionFaces.count ? decisionFaces[idx] : "?"
                let key = "label_\(theme.id)_\(geometry.kind.rawValue)_\(face.value)_\(text)"
                texture = try? KawaiiFaceTextureFactory.makeLabelTexture(
                    key: key,
                    text: text,
                    kind: .decision,
                    theme: theme
                )
            case .coin:
                let text = (face.value == 1) ? "正" : "反"
                let key = "label_\(theme.id)_\(geometry.kind.rawValue)_\(face.value)_\(text)"
                texture = try? KawaiiFaceTextureFactory.makeLabelTexture(
                    key: key,
                    text: text,
                    kind: .coin,
                    theme: theme
                )
            case .d4:
                let corners = face.cornerLabels.map(String.init)
                let joined = corners.joined(separator: "-")
                let key = "label_\(theme.id)_\(geometry.kind.rawValue)_\(face.value)_\(joined)"
                texture = try? KawaiiFaceTextureFactory.makeLabelTexture(
                    key: key,
                    text: "\(face.value)",
                    cornerTexts: corners,
                    polygon2D: facePolygons2D[face.value] ?? [],
                    kind: .d4,
                    theme: theme
                )
            case .d8, .d12, .d20:
                let text = "\(face.value)"
                let poly = facePolygons2D[face.value] ?? []
                let key = "label_\(theme.id)_\(geometry.kind.rawValue)_\(face.value)_\(text)"
                texture = try? KawaiiFaceTextureFactory.makeLabelTexture(
                    key: key,
                    text: text,
                    polygon2D: poly,
                    kind: geometry.kind,
                    theme: theme,
                    isTopHighlighted: false
                )
            }
            if let tex = texture {
                normalFaceTextures[face.value] = tex
            }
        }
        applyFaceMaterials()
    }

    /// Highlights the winning flat top face of multi-facet polyhedra (`D8/D12/D20`) at rest and gently dims
    /// neighboring tilted faces so the true top face is immediately unmistakable in every color theme.
    func setSettledTopFace(_ face: Int?) {
        let target = supportsTopFaceHighlight ? face : nil
        guard highlightedTopFace != target else { return }
        highlightedTopFace = target
        applyFaceMaterials()
    }

    private func applyFaceMaterials() {
        for face in geometry.faces {
            guard let faceEntity = faceEntities[face.value] else { continue }
            let isTop = (highlightedTopFace == face.value)
            let tex: TextureResource?
            if isTop && supportsTopFaceHighlight {
                if let cached = highlightedFaceTextures[face.value] {
                    tex = cached
                } else {
                    let text = "\(face.value)"
                    let poly = facePolygons2D[face.value] ?? []
                    let hiKey = "label_hi_\(currentTheme.id)_\(geometry.kind.rawValue)_\(face.value)_\(text)"
                    let created = try? KawaiiFaceTextureFactory.makeLabelTexture(
                        key: hiKey,
                        text: text,
                        polygon2D: poly,
                        kind: geometry.kind,
                        theme: currentTheme,
                        isTopHighlighted: true
                    )
                    if let created {
                        highlightedFaceTextures[face.value] = created
                    }
                    tex = created ?? normalFaceTextures[face.value]
                }
            } else {
                tex = normalFaceTextures[face.value]
            }
            guard let tex else { continue }

            let opacity: Float
            if let activeTop = highlightedTopFace, supportsTopFaceHighlight {
                opacity = (face.value == activeTop) ? 1.0 : 0.44
            } else {
                opacity = 1.0
            }

            var mat = UnlitMaterial()
            mat.color = .init(tint: .white, texture: .init(tex))
            mat.blending = .transparent(opacity: .init(floatLiteral: opacity))
            mat.opacityThreshold = 0.02
            mat.faceCulling = .back
            faceEntity.model?.materials = [mat]
        }
    }

    func applyPose(
        _ pose: DicePose,
        materialKind: DiceMaterialKind = .gummy,
        chargeJitterXZ: SIMD2<Float> = .zero,
        chargeScaleY: Float = 1.0,
        chargeTilt: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])
    ) {
        rootXZ.position = SIMD3<Float>(
            pose.positionXZ.x + homeOffset.x + chargeJitterXZ.x,
            0,
            pose.positionXZ.y + homeOffset.y + chargeJitterXZ.y
        )
        let baseScale = (materialKind == .gummy) ? pose.scale : SIMD3<Float>(repeating: 1)
        if abs(chargeScaleY - 1.0) > 1e-4 {
            let sxz = 1.0 / sqrt(max(chargeScaleY, 0.6))
            squashPivot.scale = SIMD3<Float>(baseScale.x * sxz, baseScale.y * chargeScaleY, baseScale.z * sxz)
        } else {
            squashPivot.scale = baseScale
        }
        liftNode.position = SIMD3<Float>(0, pose.elevationY, 0)
        rotNode.orientation = simd_normalize(chargeTilt * pose.orientation)
    }
}

/// Lightweight 3D burst particle for 6-point confetti/stars, 1-point droplets, and everyday sugar sparkles.
@MainActor
private struct GummyParticle {
    let entity: ModelEntity
    var velocity: SIMD3<Float>
    var angularVelocity: SIMD3<Float>
    var age: Float = 0
    let lifetime: Float
    let gravity: Float
}

/// Main Observable scene & interaction controller uniting RollTrajectoryEngine, RealityKit 3D rig, Audio, and Haptics.
@MainActor
@Observable
final class GummyDiceSceneController {
    let bowl = BowlGeometry.standard
    var dishRadius: Float { bowl.outerRadius }

    // Observable UI state
    var hasEverRolled: Bool = false
    var isRolling: Bool = false
    private(set) var diceCount: Int = 1
    private(set) var dieKind: DieKind = .pips
    private(set) var decisionFaces: [String] = DecisionFacePreset.foodFaces

    // Shared-bowl multi-body physics session + per-die visual rigs (Q2/Q9)
    private var session = MultiDicePhysicsSession(count: 1, kind: .pips, bowl: .standard)
    private var rigs: [GummyDiceEntityRig] = []
    private let diceRoot = Entity()

    // Runtime preferences synced from SwiftUI @AppStorage
    var currentTheme: DiceFlavorTheme = .strawberry
    var isDarkMode: Bool = false
    var soundEnabled: Bool = true
    var hapticsEnabled: Bool = true
    var reduceMotion: Bool = false

    // RealityKit scene nodes
    let sceneRoot = Entity()
    private var cameraEntity: PerspectiveCamera?
    private var dishEntity: ModelEntity?
    private var dishRimEntity: ModelEntity?
    private var rimArcEntity: ModelEntity?
    private var rippleRingEntity: ModelEntity?
    private var particleRoot = Entity()
    private var particles: [GummyParticle] = []

    // Camera math snapshot for 3D-to-2D single-die touch hit-testing & flick projection (Q6)
    private var cameraPosition = SIMD3<Float>(0, 0.38, 0.14)
    private let cameraTarget = SIMD3<Float>(0, 0.014, 0)
    private let cameraAzimuthRad: Float = 8.0 * .pi / 180.0
    private let cameraFovDegrees: Float = 34.0
    private var viewportSize = CGSize(width: 400, height: 800)

    // Effect animation timers
    private var rippleAge: Float = -1
    private var coreFlashAge: Float = -1
    private var rimArcAge: Float = -1
    private var rimArcIntensity: Float = 0

    // Long-press charge state driven cleanly in stepFrame (Q6/Q10)
    private var isTouchHolding: Bool = false
    private var touchHoldElapsed: Float = 0
    private var chargeTargetIndex: Int? = nil
    private var chargePulseCooldown: Float = 0
    private(set) var chargeProgress: Float = 0

    /// Layout clearance profile so the 3D bowl frames cleanly across narrow phones, folded/unfolded iPhone Duo,
    /// wide single-row landscape HUDs, and half-folded Tabletop/Book split stages.
    enum StageFramingMode: Equatable {
        case stackedBottomHUD
        case singleRowBottomHUD
        case dedicatedSplitStage
    }

    // Viewport aspect ratio (width / height) & hinge posture state for iPhone Duo / iPad framing
    private var viewportAspect: Float = 0.5
    private var framingMode: StageFramingMode = .stackedBottomHUD
    private var hingeElevationOffsetDeg: Float = 0

    // Feedback controllers
    private let audio = JellyAudioSynthesizer()
    private let haptics = GummyHapticsController()
    private var isSceneBuilt = false

    var supportsHaptics: Bool {
        haptics.supportsHaptics
    }

    func buildSceneIfNeeded(theme: DiceFlavorTheme, isDarkMode: Bool) {
        self.currentTheme = theme
        self.isDarkMode = isDarkMode
        guard !isSceneBuilt else {
            updateAppearance(theme: theme, isDarkMode: isDarkMode)
            return
        }
        isSceneBuilt = true

        // 1. 70° Overhead PerspectiveCamera (Elevation 70°, Azimuth 8°, crisp top-face + full frosted dish framing)
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewOrientation = .horizontal
        camera.camera.fieldOfViewInDegrees = 34
        self.cameraEntity = camera
        updateCameraFraming()
        sceneRoot.addChild(camera)

        // 2. Bright soft pastel studio 3-point lighting for glossy gummy highlights + grounding shadows
        let keyLight = DirectionalLight()
        keyLight.light.color = .white
        keyLight.light.intensity = 2200
        keyLight.shadow = DirectionalLightComponent.Shadow(maximumDistance: 1.0, depthBias: 0.001)
        keyLight.look(at: .zero, from: SIMD3<Float>(0.16, 0.36, 0.18), relativeTo: nil)
        sceneRoot.addChild(keyLight)

        let rimLight = DirectionalLight()
        rimLight.light.color = UIColor(red: 1.0, green: 0.92, blue: 0.98, alpha: 1.0)
        rimLight.light.intensity = 1200
        rimLight.look(at: .zero, from: SIMD3<Float>(-0.22, 0.20, -0.18), relativeTo: nil)
        sceneRoot.addChild(rimLight)

        let topFill = PointLight()
        topFill.light.color = .white
        topFill.light.intensity = 900
        topFill.light.attenuationRadius = 2.0
        topFill.position = SIMD3<Float>(0.02, 0.28, 0.10)
        sceneRoot.addChild(topFill)

        // 3. 3D Shallow Beveled Tray/Bowl matching BowlGeometry.standard floor concavity & 1.25cm raised rim (Q7)
        let dish = ModelEntity(mesh: Self.makeShallowBowlMesh(bowl: bowl))
        dish.position = .zero
        sceneRoot.addChild(dish)
        self.dishEntity = dish

        // Sleek luminous accent lip hugging the top bevel of the shallow bowl
        let rim = ModelEntity(mesh: Self.makeRimAccentMesh(bowl: bowl))
        rim.position = .zero
        sceneRoot.addChild(rim)
        self.dishRimEntity = rim

        // Localized rim-hit light arc that flares at the exact impact azimuth when a die strikes the wall (Q7)
        let rimArc = ModelEntity(mesh: Self.makeRimArcMesh(bowl: bowl))
        rimArc.isEnabled = false
        sceneRoot.addChild(rimArc)
        self.rimArcEntity = rimArc

        // Rainbow ripple disc for 3+ streak celebrations (hidden until triggered)
        let rippleDiameter = bowl.innerRimRadius * 1.92
        let ripple = ModelEntity(mesh: .generatePlane(width: rippleDiameter, depth: rippleDiameter, cornerRadius: rippleDiameter * 0.5))
        ripple.position = SIMD3<Float>(0, bowl.floorConcavity + 0.0008, 0)
        ripple.isEnabled = false
        sceneRoot.addChild(ripple)
        self.rippleRingEntity = ripple

        // 4. Cute Die Rigs (1-3 dice)
        sceneRoot.addChild(diceRoot)
        rebuildDice()

        // 5. Particle container
        sceneRoot.addChild(particleRoot)

        updateAppearance(theme: theme, isDarkMode: isDarkMode)
        audio.prepareIfNeeded()
        haptics.prepare()
    }

    func setDiceCount(_ count: Int) {
        let clamped = min(max(count, MultiDiceLayout.supportedCounts.lowerBound), MultiDiceLayout.supportedCounts.upperBound)
        guard clamped != diceCount else { return }
        diceCount = clamped
        if isSceneBuilt {
            rebuildDice()
        }
    }

    func setDieKind(_ kind: DieKind) {
        guard kind != dieKind else { return }
        dieKind = kind
        if isSceneBuilt {
            rebuildDice()
        }
    }

    func setDecisionFaces(_ faces: [String]) {
        guard faces != decisionFaces else { return }
        decisionFaces = faces
        if isSceneBuilt {
            for rig in rigs {
                rig.applyTheme(currentTheme, isDarkMode: isDarkMode, decisionFaces: decisionFaces)
            }
        }
    }

    func setViewportSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        viewportSize = size
        let aspect = Float(size.width / size.height)
        guard abs(aspect - viewportAspect) > 0.001 else { return }
        viewportAspect = aspect
        updateCameraFraming()
    }

    func setFramingMode(_ mode: StageFramingMode) {
        guard framingMode != mode else { return }
        framingMode = mode
        updateCameraFraming()
    }

    /// Subtly tracks iPhone Duo's physical hinge angle when partially open so the 3D tray feels grounded in tabletop mode.
    func setHingeAngleDegrees(_ degrees: Double?) {
        let targetOffset: Float
        if let deg = degrees {
            // Map ~85°...165° hinge opening smoothly into a gentle -5°...+2° camera elevation response
            let normalized = Float(min(max((deg - 125.0) / 40.0, -1.0), 1.0))
            targetOffset = normalized * 3.5 - 1.5
        } else {
            targetOffset = 0
        }
        guard abs(targetOffset - hingeElevationOffsetDeg) > 0.15 else { return }
        hingeElevationOffsetDeg = targetOffset
        updateCameraFraming()
    }

    private func updateCameraFraming() {
        guard let camera = cameraEntity else { return }
        let tanHalfX = tan((cameraFovDegrees * .pi / 180.0) * 0.5)
        let effectiveRadius: Float = diceCount == 1 ? 0.103 : 0.115
        let fillX: Float = 0.84
        let fillY: Float
        switch framingMode {
        case .stackedBottomHUD:
            fillY = 0.65
        case .singleRowBottomHUD:
            fillY = 0.72
        case .dedicatedSplitStage:
            fillY = 0.84
        }
        let distForWidth = effectiveRadius / (fillX * tanHalfX)
        let distForHeight = (effectiveRadius * max(viewportAspect, 0.25)) / (fillY * tanHalfX)
        let distance = max(distForWidth, distForHeight)

        // Steeper overhead framing on D20/D12 clearly separates the flat top triangle from the front-sloping neighbor
        let baseElevDeg: Float = (dieKind == .d20) ? 76.0 : ((dieKind == .d12) ? 73.0 : 70.0)
        let elevDeg = min(max(baseElevDeg + hingeElevationOffsetDeg, 64.0), 79.0)
        let elevRad: Float = elevDeg * .pi / 180.0
        let azimRad = cameraAzimuthRad
        let polar = (.pi / 2) - elevRad
        let camPos = SIMD3<Float>(
            cameraTarget.x + distance * sin(polar) * sin(azimRad),
            cameraTarget.y + distance * cos(polar),
            cameraTarget.z + distance * sin(polar) * cos(azimRad)
        )
        cameraPosition = camPos
        camera.look(at: cameraTarget, from: camPos, relativeTo: nil)
    }

    private func rebuildDice() {
        updateCameraFraming()
        cancelCharge()
        for rig in rigs {
            rig.rootXZ.removeFromParent()
        }
        session = MultiDicePhysicsSession(count: diceCount, kind: dieKind, bowl: bowl)
        rigs = zip(session.currentPoses, session.lastSettledFaces).map { pose, face in
            let rig = GummyDiceEntityRig(
                geometry: session.geometry,
                homeOffset: .zero,
                theme: currentTheme,
                isDarkMode: isDarkMode,
                decisionFaces: decisionFaces
            )
            rig.setSettledTopFace(face)
            rig.applyPose(pose, materialKind: currentTheme.materialKind)
            diceRoot.addChild(rig.rootXZ)
            return rig
        }
        isRolling = false
        haptics.stopAll()
        clearParticles()
    }

    // MARK: - 3D Shallow Bowl & Rim Arc Lathe Meshes (Q7)

    private static func makeShallowBowlMesh(bowl: BowlGeometry) -> MeshResource {
        // Cross-section (radius, y) from center floor -> concave curve -> beveled 1.25cm lip -> outer wall -> flat base
        let rIn = bowl.innerRimRadius
        let rOut = bowl.outerRadius
        let hRim = bowl.rimHeight
        let profile: [(r: Float, y: Float)] = [
            (0.000, bowl.floorHeight(atRadius: 0.000)),
            (0.020, bowl.floorHeight(atRadius: 0.020)),
            (0.045, bowl.floorHeight(atRadius: 0.045)),
            (0.068, bowl.floorHeight(atRadius: 0.068)),
            (0.078, bowl.floorHeight(atRadius: 0.078)),
            (0.0815, bowl.floorHeight(atRadius: 0.0815) + 0.0014),
            (rIn,    bowl.floorHeight(atRadius: rIn) + 0.0046),
            (rIn + 0.0016, hRim * 0.78),
            (rIn + 0.0028, hRim),
            (rIn + 0.0048, hRim + 0.0009),
            (rOut - 0.0010, hRim + 0.0002),
            (rOut, hRim * 0.78),
            (rOut - 0.0012, -0.0055),
            (0.000, -0.0055),
        ]
        return buildLatheMesh(name: "shallow_bowl", profile: profile, segments: 72)
    }

    private static func makeRimAccentMesh(bowl: BowlGeometry) -> MeshResource {
        let rIn = bowl.innerRimRadius
        let rOut = bowl.outerRadius
        let hRim = bowl.rimHeight
        let profile: [(r: Float, y: Float)] = [
            (rIn + 0.0024, hRim + 0.0003),
            (rIn + 0.0048, hRim + 0.0014),
            (rOut - 0.0008, hRim + 0.0006),
            (rOut + 0.0004, hRim - 0.0008),
        ]
        return buildLatheMesh(name: "bowl_rim_accent", profile: profile, segments: 72)
    }

    private static func makeRimArcMesh(bowl: BowlGeometry) -> MeshResource {
        // Curved ±24° glowing arc along the inner rim lip centered around +X (theta = 0)
        let rInner = bowl.innerRimRadius + 0.0012
        let rOuter = bowl.outerRadius - 0.0006
        let yLow = bowl.rimHeight * 0.62
        let yHigh = bowl.rimHeight + 0.0020
        let arcSteps = 18
        let halfArc: Float = 24.0 * .pi / 180.0

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        for j in 0...arcSteps {
            let frac = Float(j) / Float(arcSteps)
            let theta = -halfArc + frac * (2.0 * halfArc)
            let c = cos(theta)
            let s = sin(theta)
            // Inner lower lip -> top crest -> outer lip (x = r cos θ, z = -r sin θ)
            let p0 = SIMD3<Float>(rInner * c, yLow, -rInner * s)
            let p1 = SIMD3<Float>(((rInner + rOuter) * 0.5) * c, yHigh, -((rInner + rOuter) * 0.5) * s)
            let p2 = SIMD3<Float>(rOuter * c, yLow + 0.003, -rOuter * s)
            positions.append(contentsOf: [p0, p1, p2])
            normals.append(contentsOf: [
                simd_normalize(SIMD3<Float>(-c, 0.7, s)),
                SIMD3<Float>(0, 1, 0),
                simd_normalize(SIMD3<Float>(c, 0.7, -s)),
            ])
            uvs.append(contentsOf: [SIMD2<Float>(frac, 0), SIMD2<Float>(frac, 0.5), SIMD2<Float>(frac, 1)])
        }

        for j in 0..<arcSteps {
            let a = UInt32(j * 3)
            let b = UInt32((j + 1) * 3)
            for strip: UInt32 in 0..<2 {
                indices.append(contentsOf: [a + strip, a + strip + 1, b + strip + 1])
                indices.append(contentsOf: [a + strip, b + strip + 1, b + strip])
            }
        }

        var desc = MeshDescriptor(name: "bowl_rim_hit_arc")
        desc.positions = MeshBuffers.Positions(positions)
        desc.normals = MeshBuffers.Normals(normals)
        desc.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        desc.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [desc])) ?? .generateSphere(radius: 0.005)
    }

    private static func buildLatheMesh(
        name: String,
        profile: [(r: Float, y: Float)],
        segments: Int
    ) -> MeshResource {
        let pCount = profile.count
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(pCount * (segments + 1))
        normals.reserveCapacity(pCount * (segments + 1))
        uvs.reserveCapacity(pCount * (segments + 1))

        // Precompute smooth 2D outward profile normals `(nr, ny)` using `(dr, dy)` rotated +90° -> `(-dy, dr)`
        var profNormals: [(nr: Float, ny: Float)] = []
        for k in 0..<pCount {
            let prev = profile[max(0, k - 1)]
            let next = profile[min(pCount - 1, k + 1)]
            let dr = next.r - prev.r
            let dy = next.y - prev.y
            let len = max(hypot(dr, dy), 1e-6)
            profNormals.append((-dy / len, dr / len))
        }

        for j in 0...segments {
            let u = Float(j) / Float(segments)
            let theta = u * (2.0 * .pi)
            let c = cos(theta)
            let s = sin(theta)
            for k in 0..<pCount {
                let pt = profile[k]
                let pn = profNormals[k]
                positions.append(SIMD3<Float>(pt.r * c, pt.y, -pt.r * s))
                normals.append(simd_normalize(SIMD3<Float>(pn.nr * c, pn.ny, -pn.nr * s)))
                uvs.append(SIMD2<Float>(u, Float(k) / Float(max(1, pCount - 1))))
            }
        }

        for j in 0..<segments {
            let ringA = UInt32(j * pCount)
            let ringB = UInt32((j + 1) * pCount)
            for k in 0..<(pCount - 1) {
                let a0 = ringA + UInt32(k)
                let a1 = a0 + 1
                let b0 = ringB + UInt32(k)
                let b1 = b0 + 1
                indices.append(contentsOf: [a0, a1, b1, a0, b1, b0])
            }
        }

        var desc = MeshDescriptor(name: name)
        desc.positions = MeshBuffers.Positions(positions)
        desc.normals = MeshBuffers.Normals(normals)
        desc.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        desc.primitives = .triangles(indices)
        return (try? MeshResource.generate(from: [desc])) ?? .generateCylinder(height: 0.008, radius: 0.0888)
    }

    // MARK: - Single-Die Touch Hit-Testing & Gesture Triggers (Q1/Q6)

    /// Projects each die's 3D bowl position into SwiftUI view coordinates so touching a specific die in 2-3 dice mode targets only that die.
    func hitTestDie(at point: CGPoint, in viewSize: CGSize) -> Int? {
        guard diceCount > 1, viewSize.width > 1, viewSize.height > 1 else { return nil }
        let forward = simd_normalize(cameraTarget - cameraPosition)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)

        let tanHalfX = tan((cameraFovDegrees * .pi / 180.0) * 0.5)
        let aspect = Float(viewSize.width / viewSize.height)
        let tanHalfY = tanHalfX / max(aspect, 0.2)

        var bestIndex: Int?
        var bestDist: CGFloat = .greatestFiniteMagnitude

        for (i, pose) in session.currentPoses.enumerated() {
            let worldP = SIMD3<Float>(pose.positionXZ.x, pose.elevationY, pose.positionXZ.y)
            let d = worldP - cameraPosition
            let zCam = simd_dot(d, forward)
            guard zCam > 0.02 else { continue }

            let ndcX = simd_dot(d, right) / (zCam * tanHalfX)
            let ndcY = simd_dot(d, up) / (zCam * tanHalfY)
            let sx = CGFloat(0.5 + 0.5 * ndcX) * viewSize.width
            let sy = CGFloat(0.5 - 0.5 * ndcY) * viewSize.height
            let radiusPx = CGFloat(session.geometry.boundingRadius / (zCam * tanHalfX)) * (viewSize.width * 0.5) * 1.22
            let hitRadius = max(radiusPx, 36.0)

            let dist = hypot(point.x - sx, point.y - sy)
            if dist <= hitRadius && dist < bestDist {
                bestDist = dist
                bestIndex = i
            }
        }
        return bestIndex
    }

    func beginTouchHold(targetDieIndex: Int?) {
        guard !isRolling else { return }
        isTouchHolding = true
        touchHoldElapsed = 0
        chargeProgress = 0
        chargePulseCooldown = 0
        chargeTargetIndex = targetDieIndex
    }

    func cancelCharge() {
        let wasCharging = chargeProgress > 0
        isTouchHolding = false
        touchHoldElapsed = 0
        chargeProgress = 0
        chargePulseCooldown = 0
        chargeTargetIndex = nil
        if wasCharging && !isRolling {
            for (i, pose) in session.currentPoses.enumerated() where i < rigs.count {
                rigs[i].applyPose(pose, materialKind: currentTheme.materialKind)
            }
        }
    }

    func triggerRoll() {
        cancelCharge()
        startSessionRoll(input: .tapOrShake)
    }

    func triggerFlick(screenVelocity: CGVector, targetDieIndex: Int?) {
        cancelCharge()
        // Project 2D screen swipe velocity (pt/s) onto bowl XZ plane respecting the 8° camera azimuth
        let forward = simd_normalize(cameraTarget - cameraPosition)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let rightXZ = simd_normalize(SIMD2<Float>(right.x, right.z))
        let downXZ = simd_normalize(SIMD2<Float>(-up.x, -up.z))

        let vxPt = Float(screenVelocity.dx)
        let vyPt = Float(screenVelocity.dy)
        let rawWorld = rightXZ * vxPt + downXZ * vyPt
        let rawMagPt = simd_length(rawWorld)
        // Scale swipe sensitivity gently with viewport minor dimension so flicks feel consistent
        // across folded Duo (466pt), unfolded Duo (669pt), and half-folded tabletop stage (~320pt).
        let minDim = Float(min(viewportSize.width, viewportSize.height))
        let velocityDivisor: Float = min(1320.0, max(760.0, minDim * 2.55))
        let speedMeters = min(1.75, max(0.24, rawMagPt / velocityDivisor))
        let dirXZ: SIMD2<Float> = rawMagPt > 1e-4 ? (rawWorld / rawMagPt) : SIMD2<Float>(0, -1)

        startSessionRoll(input: .flick(velocityXZ: dirXZ * speedMeters, targetIndex: targetDieIndex))
    }

    func triggerChargeRelease(power: Float, targetDieIndex: Int?) {
        cancelCharge()
        startSessionRoll(input: .chargeRelease(power: power, targetIndex: targetDieIndex))
    }

    private func startSessionRoll(input: ThrowInput) {
        guard case .started(_, let events) = session.requestRoll(
            input: input,
            material: currentTheme.materialKind,
            reduceMotion: reduceMotion
        ) else {
            return
        }
        hasEverRolled = true
        isRolling = true
        for rig in rigs {
            rig.setSettledTopFace(nil)
        }

        if hapticsEnabled {
            haptics.schedule(events: events, materialKind: currentTheme.materialKind)
        } else {
            haptics.stopAll()
        }
    }

    func updateAppearance(theme: DiceFlavorTheme, isDarkMode: Bool) {
        self.currentTheme = theme
        self.isDarkMode = isDarkMode
        for rig in rigs {
            rig.applyTheme(theme, isDarkMode: isDarkMode, coreBoost: 0, decisionFaces: decisionFaces)
        }

        let isWood = theme.materialKind == .wood
        var dishMat = PhysicallyBasedMaterial()
        let dishTint = isDarkMode ? theme.darkDishColor.uiColor : theme.lightDishColor.uiColor
        dishMat.baseColor = .init(tint: dishTint)
        dishMat.roughness = .init(floatLiteral: isWood ? 0.68 : (isDarkMode ? 0.40 : 0.38))
        dishMat.clearcoat = .init(floatLiteral: isWood ? 0.08 : 0.35)
        dishMat.emissiveColor = .init(color: dishTint)
        dishMat.emissiveIntensity = isDarkMode ? 0.16 : 0.05
        dishEntity?.model?.materials = [dishMat]

        var rimMat = PhysicallyBasedMaterial()
        let rimColor = isDarkMode ? theme.innerCoreColor.uiColor : theme.shellColor.uiColor
        rimMat.baseColor = .init(tint: rimColor)
        rimMat.roughness = .init(floatLiteral: 0.25)
        rimMat.emissiveColor = .init(color: rimColor)
        rimMat.emissiveIntensity = isDarkMode ? 0.50 : 0.28
        dishRimEntity?.model?.materials = [rimMat]
    }

    func handleForeground() {
        haptics.restartAfterForeground()
        audio.prepareIfNeeded()
    }

    func stepFrame(deltaTime rawDt: TimeInterval) {
        let dt = min(max(rawDt, 0), 0.05)
        let fdt = Float(dt)
        let materialKind = currentTheme.materialKind

        // Pure 3D long-press charge feedback (downward compression + accelerating micro-jitter + haptic ticks)
        if isTouchHolding && !isRolling {
            touchHoldElapsed += fdt
            if touchHoldElapsed >= 0.18 {
                let p = min(1.0, (touchHoldElapsed - 0.18) / 1.02)
                chargeProgress = p
                let freq: Float = 26.0 + p * 38.0
                let amp: Float = (0.0005 + p * 0.0020)
                let jitter = SIMD2<Float>(sin(touchHoldElapsed * freq) * amp, cos(touchHoldElapsed * freq * 1.17) * amp)
                let scaleY: Float = 1.0 - p * (materialKind == .gummy ? 0.16 : 0.07)
                let tiltAngle = sin(touchHoldElapsed * freq * 0.8) * (0.03 + p * 0.07)
                let tiltQ = simd_quatf(angle: tiltAngle, axis: SIMD3<Float>(0, 0, 1))

                for (i, pose) in session.currentPoses.enumerated() where i < rigs.count {
                    let affected = (chargeTargetIndex == nil || chargeTargetIndex == i)
                    if affected {
                        rigs[i].applyPose(
                            pose,
                            materialKind: materialKind,
                            chargeJitterXZ: jitter,
                            chargeScaleY: scaleY,
                            chargeTilt: tiltQ
                        )
                    } else {
                        rigs[i].applyPose(pose, materialKind: materialKind)
                    }
                }

                chargePulseCooldown -= fdt
                if chargePulseCooldown <= 0 {
                    chargePulseCooldown = max(0.045, 0.115 - p * 0.070)
                    if hapticsEnabled {
                        haptics.playChargePulse(progress: p)
                    }
                }
            }
        }

        if isRolling {
            let out = session.step(deltaTime: dt)
            for (i, pose) in out.poses.enumerated() where i < rigs.count {
                rigs[i].applyPose(pose, materialKind: materialKind)
            }

            let streak = diceCount == 1 ? max(1, session.singleDieStreakCount) : 1
            for ev in out.firedEvents {
                if soundEnabled {
                    audio.play(event: ev, materialKind: materialKind, streakCount: streak)
                }
                if ev.kind == .rimHit, let az = ev.azimuth {
                    triggerRimHitArc(azimuth: az, intensity: ev.intensity)
                }
            }

            if let outcomes = out.settledOutcomes {
                isRolling = false
                handleSettledOutcomes(outcomes)
            }
        }

        updateParticles(dt: fdt)
        updateEffects(dt: fdt)
    }

    private func triggerRimHitArc(azimuth: Float, intensity: Float) {
        guard let arc = rimArcEntity else { return }
        // Lathe convention uses x = r cos θ, z = -r sin θ, so world azimuth atan2(z, x) maps to Y rotation -azimuth
        arc.orientation = simd_quatf(angle: -azimuth, axis: SIMD3<Float>(0, 1, 0))
        arc.isEnabled = true
        rimArcAge = 0
        rimArcIntensity = min(1.0, max(0.35, intensity))
    }

    private func handleSettledOutcomes(_ outcomes: [SettledOutcome]) {
        guard !outcomes.isEmpty else { return }

        let celebrate: Bool
        let bigCelebrate: Bool
        if outcomes.count == 1 {
            celebrate = outcomes[0].streakCount >= 2
            bigCelebrate = outcomes[0].streakCount >= 3
        } else {
            celebrate = Set(outcomes.map(\.face)).count == 1
            bigCelebrate = celebrate
        }

        clearParticles()
        let share: Float = outcomes.count == 1 ? 1.0 : 0.6
        for (i, outcome) in outcomes.enumerated() where i < session.currentPoses.count {
            if i < rigs.count {
                rigs[i].setSettledTopFace(outcome.face)
            }
            spawnOutcomeParticles(
                mood: outcome.mood,
                restXZ: session.currentPoses[i].positionXZ,
                edgeLength: session.geometry.size,
                multiplier: (celebrate ? 1.5 : 1.0) * share
            )
        }

        if celebrate {
            coreFlashAge = 0
        }
        if bigCelebrate {
            rippleAge = 0
            rippleRingEntity?.isEnabled = true
        }
    }

    private func spawnOutcomeParticles(mood: OutcomeMoodTier, restXZ: SIMD2<Float>, edgeLength: Float, multiplier: Float) {
        let sizeScale = edgeLength / MultiDiceLayout.baseEdgeLength

        if mood == .poutyOne {
            // 1-point pouty cute blue water droplets gently drifting upward above die's real resting position
            let dropCount = multiplier > 1.2 ? 3 : 2
            let mesh = MeshResource.generateSphere(radius: 0.0042 * sizeScale)
            var mat = PhysicallyBasedMaterial()
            mat.baseColor = .init(tint: UIColor(red: 0.56, green: 0.85, blue: 1.0, alpha: 1.0))
            mat.clearcoat = .init(floatLiteral: 1.0)
            mat.blending = .transparent(opacity: .init(floatLiteral: 0.85))

            for i in 0..<dropCount {
                let entity = ModelEntity(mesh: mesh, materials: [mat])
                let xOff = (Float(i) - Float(dropCount - 1) * 0.5) * 0.022 * sizeScale
                entity.position = SIMD3<Float>(restXZ.x + xOff, edgeLength * 0.92, restXZ.y - 0.008 * sizeScale)
                particleRoot.addChild(entity)
                particles.append(GummyParticle(
                    entity: entity,
                    velocity: SIMD3<Float>(xOff * 0.6, 0.065, -0.012),
                    angularVelocity: .zero,
                    lifetime: 0.85,
                    gravity: 0.04
                ))
            }
            return
        }

        let baseCount = (mood == .luckySix) ? 18 : 9
        let count = max(1, Int(round(Float(baseCount) * multiplier)))
        let sphereMesh = MeshResource.generateSphere(radius: (mood == .luckySix ? 0.0046 : 0.0034) * sizeScale)
        let starMesh = MeshResource.generateBox(size: 0.0062 * sizeScale, cornerRadius: 0.0018 * sizeScale)

        let palette: [UIColor] = mood == .luckySix
            ? [
                currentTheme.pipAccentColor.uiColor,
                UIColor(red: 1.0, green: 0.78, blue: 0.12, alpha: 1.0),
                currentTheme.shellColor.uiColor,
                UIColor(red: 0.54, green: 0.92, blue: 0.74, alpha: 1.0),
                .white,
            ]
            : [currentTheme.shellColor.uiColor, currentTheme.innerCoreColor.uiColor, .white]

        for i in 0..<count {
            let useStar = mood == .luckySix && i.isMultiple(of: 2)
            var mat = PhysicallyBasedMaterial()
            mat.baseColor = .init(tint: palette[i % palette.count])
            mat.roughness = .init(floatLiteral: 0.15)
            mat.emissiveColor = .init(color: palette[i % palette.count])
            mat.emissiveIntensity = mood == .luckySix ? 0.45 : 0.20

            let entity = ModelEntity(mesh: useStar ? starMesh : sphereMesh, materials: [mat])
            let angle = (Float(i) / Float(count)) * (.pi * 2) + Float.random(in: -0.25...0.25)
            let speed = Float.random(in: 0.07...0.15) * (mood == .luckySix ? 1.25 : 0.85) * sizeScale
            entity.position = SIMD3<Float>(restXZ.x, edgeLength * 0.65, restXZ.y)
            particleRoot.addChild(entity)

            particles.append(GummyParticle(
                entity: entity,
                velocity: SIMD3<Float>(cos(angle) * speed, Float.random(in: 0.11...0.21), sin(angle) * speed),
                angularVelocity: SIMD3<Float>(Float.random(in: -6...6), Float.random(in: -6...6), Float.random(in: -6...6)),
                lifetime: Float.random(in: 0.60...0.92),
                gravity: 0.42
            ))
        }
    }

    private func clearParticles() {
        for p in particles {
            p.entity.removeFromParent()
        }
        particles.removeAll(keepingCapacity: true)
    }

    private func updateParticles(dt: Float) {
        var i = particles.count - 1
        while i >= 0 {
            particles[i].age += dt
            if particles[i].age >= particles[i].lifetime {
                particles[i].entity.removeFromParent()
                particles.remove(at: i)
            } else {
                particles[i].velocity.y -= particles[i].gravity * dt
                particles[i].entity.position += particles[i].velocity * dt
                let rotDelta = simd_quatf(angle: simd_length(particles[i].angularVelocity) * dt, axis: simd_length(particles[i].angularVelocity) > 0.001 ? simd_normalize(particles[i].angularVelocity) : [0, 1, 0])
                particles[i].entity.orientation = rotDelta * particles[i].entity.orientation
                let progress = particles[i].age / particles[i].lifetime
                let s = max(0.01, 1.0 - progress * 0.9)
                particles[i].entity.scale = SIMD3<Float>(repeating: s)
            }
            i -= 1
        }
    }

    private func updateEffects(dt: Float) {
        // Warm inner core flash on ×2 / ×3+ streaks
        if coreFlashAge >= 0 {
            coreFlashAge += dt
            let duration: Float = 0.65
            let boost: Float = coreFlashAge >= duration ? 0 : sin((coreFlashAge / duration) * .pi)
            if coreFlashAge >= duration {
                coreFlashAge = -1
            }
            for rig in rigs {
                rig.applyTheme(currentTheme, isDarkMode: isDarkMode, coreBoost: boost, decisionFaces: decisionFaces)
            }
        }

        // Localized glowing rim-hit arc fading smoothly along the shallow bowl lip (Q7)
        if rimArcAge >= 0, let arc = rimArcEntity {
            rimArcAge += dt
            let duration: Float = 0.36
            if rimArcAge >= duration {
                rimArcAge = -1
                arc.isEnabled = false
            } else {
                let t = rimArcAge / duration
                let alpha = (1.0 - t) * (1.0 - t) * min(0.85, 0.35 + rimArcIntensity * 0.55)
                var mat = UnlitMaterial(color: isDarkMode ? .white : currentTheme.pipAccentColor.uiColor)
                mat.blending = .transparent(opacity: .init(floatLiteral: alpha))
                arc.model?.materials = [mat]
            }
        }

        // Expanding pastel rainbow ripple across the Stage Dish on ×3+ streaks
        if rippleAge >= 0, let ripple = rippleRingEntity {
            rippleAge += dt
            let duration: Float = 1.05
            if rippleAge >= duration {
                rippleAge = -1
                ripple.isEnabled = false
            } else {
                let t = rippleAge / duration
                let scale = 0.25 + t * 0.85
                ripple.scale = SIMD3<Float>(scale, 1, scale)
                let hue = CGFloat(t.truncatingRemainder(dividingBy: 1.0))
                let color = UIColor(hue: hue, saturation: 0.68, brightness: 1.0, alpha: 1.0)
                var mat = UnlitMaterial(color: color)
                mat.blending = .transparent(opacity: .init(floatLiteral: (1.0 - t) * 0.55))
                ripple.model?.materials = [mat]
            }
        }
    }
}
