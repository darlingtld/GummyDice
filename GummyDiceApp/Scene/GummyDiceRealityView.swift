import GummyDiceEngine
import RealityKit
import SwiftUI

/// SwiftUI RealityView hosting the pure virtual 3D gummy dice stage (zero AR camera permissions).
struct GummyDiceRealityView: View {
    let controller: GummyDiceSceneController
    let theme: DiceFlavorTheme
    let isDarkMode: Bool

    @State private var updateSubscription: EventSubscription?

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
            controller.setViewportSize(newSize)
        }
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { _ in
                    controller.triggerRoll()
                }
        )
    }
}
