import GummyDiceEngine
import RealityKit
import SwiftUI

/// SwiftUI RealityView hosting the pure virtual 3D gummy dice stage (zero AR camera permissions).
struct GummyDiceRealityView: View {
    let controller: GummyDiceSceneController
    let theme: DiceFlavorTheme
    let isDarkMode: Bool

    @State private var updateSubscription: EventSubscription?
    @State private var viewSize: CGSize = .zero

    // Unified Tap / Flick / Long-Press Charge gesture tracking (Q1/Q6)
    @State private var isTrackingTouch: Bool = false
    @State private var touchStartTime: TimeInterval = 0
    @State private var lastSamplePoint: CGPoint = .zero
    @State private var lastSampleTime: TimeInterval = 0
    @State private var smoothedVelocity: CGVector = .zero
    @State private var isFlickGesture: Bool = false
    @State private var activeTargetDieIndex: Int? = nil

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            controller.buildSceneIfNeeded(theme: theme, isDarkMode: isDarkMode)
            content.add(controller.sceneRoot)
            updateSubscription = content.subscribe(to: SceneEvents.Update.self) { event in
                controller.stepFrame(deltaTime: event.deltaTime)
            }
        } update: { _ in
            controller.updateAppearance(theme: theme, isDarkMode: isDarkMode)
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            viewSize = newSize
            controller.setViewportSize(newSize)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let now = value.time.timeIntervalSinceReferenceDate
                    if !isTrackingTouch {
                        isTrackingTouch = true
                        touchStartTime = now
                        lastSamplePoint = value.location
                        lastSampleTime = now
                        smoothedVelocity = .zero
                        isFlickGesture = false
                        let hitIdx = controller.hitTestDie(at: value.startLocation, in: viewSize)
                        activeTargetDieIndex = hitIdx
                        controller.beginTouchHold(targetDieIndex: hitIdx)
                        return
                    }

                    let dt = max(now - lastSampleTime, 1.0 / 240.0)
                    let instVx = (value.location.x - lastSamplePoint.x) / dt
                    let instVy = (value.location.y - lastSamplePoint.y) / dt
                    smoothedVelocity = CGVector(
                        dx: smoothedVelocity.dx * 0.45 + instVx * 0.55,
                        dy: smoothedVelocity.dy * 0.45 + instVy * 0.55
                    )
                    lastSamplePoint = value.location
                    lastSampleTime = now

                    let dragDist = hypot(value.translation.width, value.translation.height)
                    if dragDist >= 14.0 && !isFlickGesture {
                        isFlickGesture = true
                        controller.cancelCharge()
                    }
                }
                .onEnded { value in
                    defer {
                        isTrackingTouch = false
                        isFlickGesture = false
                        activeTargetDieIndex = nil
                        smoothedVelocity = .zero
                    }

                    let now = value.time.timeIntervalSinceReferenceDate
                    let totalDt = max(now - touchStartTime, 0.02)
                    let dragDist = hypot(value.translation.width, value.translation.height)
                    let targetIdx = activeTargetDieIndex

                    if isFlickGesture || dragDist >= 14.0 {
                        let avgVx = value.translation.width / totalDt
                        let avgVy = value.translation.height / totalDt
                        let smMag = hypot(smoothedVelocity.dx, smoothedVelocity.dy)
                        let avgMag = hypot(avgVx, avgVy)
                        let finalVel = smMag > avgMag * 0.55
                            ? smoothedVelocity
                            : CGVector(dx: avgVx, dy: avgVy)
                        controller.triggerFlick(screenVelocity: finalVel, targetDieIndex: targetIdx)
                    } else if controller.chargeProgress > 0.01 {
                        controller.triggerChargeRelease(power: controller.chargeProgress, targetDieIndex: targetIdx)
                    } else {
                        controller.triggerRoll()
                    }
                }
        )
    }
}
