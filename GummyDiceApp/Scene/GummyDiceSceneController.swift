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

    init(
        geometry: DieGeometry,
        homeOffset: SIMD2<Float>,
        theme: DiceFlavorTheme,
        isDarkMode: Bool,
        decisionFaces: [String]
    ) {
        self.geometry = geometry
        self.homeOffset = homeOffset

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
                entity.position = face.center + n * 0.00045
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

        for face in geometry.faces {
            guard let faceEntity = faceEntities[face.value] else { continue }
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
                let key = "label_\(theme.id)_\(geometry.kind.rawValue)_\(face.value)_\(text)"
                texture = try? KawaiiFaceTextureFactory.makeLabelTexture(
                    key: key,
                    text: text,
                    kind: geometry.kind,
                    theme: theme
                )
            }
            if let tex = texture {
                var mat = UnlitMaterial()
                mat.color = .init(tint: .white, texture: .init(tex))
                mat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
                mat.opacityThreshold = 0.02
                mat.faceCulling = .back
                faceEntity.model?.materials = [mat]
            }
        }
    }

    func applyPose(_ pose: DicePose, materialKind: DiceMaterialKind = .gummy) {
        rootXZ.position = SIMD3<Float>(pose.positionXZ.x + homeOffset.x, 0, pose.positionXZ.y + homeOffset.y)
        squashPivot.scale = (materialKind == .gummy) ? pose.scale : SIMD3<Float>(repeating: 1)
        liftNode.position = SIMD3<Float>(0, pose.elevationY, 0)
        rotNode.orientation = pose.orientation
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
    let dishRadius: Float = 0.0888

    // Observable UI state
    var hasEverRolled: Bool = false
    var isRolling: Bool = false
    private(set) var diceCount: Int = 1
    private(set) var dieKind: DieKind = .pips
    private(set) var decisionFaces: [String] = DecisionFacePreset.foodFaces

    // One independent physics engine + entity rig per die
    private var layout = MultiDiceLayout.layout(count: 1)
    private var engines: [RollTrajectoryEngine] = []
    private var rigs: [GummyDiceEntityRig] = []
    private var rollOutcomes: [SettledOutcome?] = []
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
    private var rippleRingEntity: ModelEntity?
    private var particleRoot = Entity()
    private var particles: [GummyParticle] = []

    // Ripple & core-flash animation timers
    private var rippleAge: Float = -1
    private var coreFlashAge: Float = -1

    // Viewport aspect ratio (width / height) for aspect-safe camera framing across iPhone and iPad
    private var viewportAspect: Float = 0.5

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

        // 3. Frosted Stage Dish (0.089m radius, full circle framed cleanly in portrait)
        let dishRadius = self.dishRadius
        let dish = ModelEntity(mesh: .generateCylinder(height: 0.007, radius: dishRadius))
        dish.position = SIMD3<Float>(0, -0.0035, 0)
        dish.components.set(InputTargetComponent())
        dish.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(dishRadius * 2, 0.01, dishRadius * 2))]))
        sceneRoot.addChild(dish)
        self.dishEntity = dish

        // Subtle luminous edge ring around the frosted dish
        let rim = ModelEntity(mesh: .generateCylinder(height: 0.005, radius: dishRadius * 1.028))
        rim.position = SIMD3<Float>(0, -0.0048, 0)
        sceneRoot.addChild(rim)
        self.dishRimEntity = rim

        // Rainbow ripple disc for 3+ streak celebrations (hidden until triggered)
        let ripple = ModelEntity(mesh: .generatePlane(width: dishRadius * 2.0, depth: dishRadius * 2.0, cornerRadius: dishRadius))
        ripple.position = SIMD3<Float>(0, 0.0006, 0)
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
        let aspect = Float(size.width / size.height)
        guard abs(aspect - viewportAspect) > 0.001 else { return }
        viewportAspect = aspect
        updateCameraFraming()
    }

    private func updateCameraFraming() {
        guard let camera = cameraEntity else { return }
        let baseDistance: Float = diceCount == 1 ? 0.375 : 0.425
        let distance = baseDistance * max(1.0, viewportAspect * 1.12)
        let elevRad: Float = 70.0 * .pi / 180.0
        let azimRad: Float = 8.0 * .pi / 180.0
        let polar = (.pi / 2) - elevRad
        let target = SIMD3<Float>(0, 0.014, 0)
        let camPos = SIMD3<Float>(
            target.x + distance * sin(polar) * sin(azimRad),
            target.y + distance * cos(polar),
            target.z + distance * sin(polar) * cos(azimRad)
        )
        camera.look(at: target, from: camPos, relativeTo: nil)
    }

    private func rebuildDice() {
        updateCameraFraming()
        for rig in rigs {
            rig.rootXZ.removeFromParent()
        }
        layout = MultiDiceLayout.layout(count: diceCount)
        let initialFaces = dieKind == .coin
            ? [1, 2, 1]
            : [dieKind.faceCount, max(1, dieKind.faceCount / 2), max(1, dieKind.faceCount - 1)]
        engines = layout.homeOffsets.indices.map { i in
            RollTrajectoryEngine(
                kind: dieKind,
                edgeLength: layout.edgeLength,
                cornerRadius: layout.cornerRadius,
                dishRadius: dishRadius,
                maxSwayFraction: layout.maxSwayFraction,
                initialFace: initialFaces[i]
            )
        }
        rigs = zip(engines, layout.homeOffsets).map { engine, home in
            let rig = GummyDiceEntityRig(
                geometry: engine.geometry,
                homeOffset: home,
                theme: currentTheme,
                isDarkMode: isDarkMode,
                decisionFaces: decisionFaces
            )
            rig.applyPose(engine.currentPose, materialKind: currentTheme.materialKind)
            diceRoot.addChild(rig.rootXZ)
            return rig
        }
        rollOutcomes = Array(repeating: nil, count: engines.count)
        isRolling = false
        haptics.stopAll()
        clearParticles()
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

    func triggerRoll() {
        // All dice are thrown together, so one shared mis-tap guard keeps them in sync
        guard !engines.isEmpty,
              !engines.contains(where: { $0.activePlan != nil && $0.elapsed < $0.mistapGuardSeconds }) else {
            return
        }

        var events: [FeedbackEvent] = []
        for engine in engines {
            if case .started(let plan, _) = engine.requestRoll(reduceMotion: reduceMotion) {
                events.append(contentsOf: plan.events)
            }
        }
        hasEverRolled = true
        isRolling = true
        rollOutcomes = Array(repeating: nil, count: engines.count)

        if hapticsEnabled {
            events.sort { $0.time < $1.time }
            haptics.schedule(events: events, materialKind: currentTheme.materialKind)
        } else {
            haptics.stopAll()
        }
    }

    func handleForeground() {
        haptics.restartAfterForeground()
        audio.prepareIfNeeded()
    }

    func stepFrame(deltaTime rawDt: TimeInterval) {
        let dt = min(max(rawDt, 0), 0.05)
        let materialKind = currentTheme.materialKind

        for (i, engine) in engines.enumerated() {
            let out = engine.step(deltaTime: dt, reduceMotion: reduceMotion)
            rigs[i].applyPose(out.pose, materialKind: materialKind)

            // Fire millisecond-accurate sound effects for any newly crossed events
            if soundEnabled {
                let streak = diceCount == 1 ? max(1, engine.streakCount) : 1
                for ev in out.firedEvents {
                    audio.play(event: ev, materialKind: materialKind, streakCount: streak)
                }
            }
            if let settled = out.settledOutcome {
                rollOutcomes[i] = settled
            }
        }

        // Trigger visual easter eggs once every die has come to rest
        if isRolling, engines.allSatisfy({ $0.activePlan == nil }) {
            isRolling = false
            handleSettledOutcomes()
        }

        updateParticles(dt: Float(dt))
        updateEffects(dt: Float(dt))
    }

    private func handleSettledOutcomes() {
        let settled = rollOutcomes.enumerated().compactMap { i, outcome in outcome.map { (index: i, outcome: $0) } }
        guard !settled.isEmpty else { return }

        // One die: consecutive identical faces. Several dice: every die showing the same face in one throw.
        let celebrate: Bool
        let bigCelebrate: Bool
        if settled.count == 1 {
            celebrate = settled[0].outcome.streakCount >= 2
            bigCelebrate = settled[0].outcome.streakCount >= 3
        } else {
            celebrate = Set(settled.map(\.outcome.face)).count == 1
            bigCelebrate = celebrate
        }

        clearParticles()
        let share: Float = settled.count == 1 ? 1.0 : 0.6
        for (i, outcome) in settled {
            spawnOutcomeParticles(
                mood: outcome.mood,
                restXZ: engines[i].currentPose.positionXZ + layout.homeOffsets[i],
                edgeLength: layout.edgeLength,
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
