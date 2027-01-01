import SwiftUI
import UIKit

@main
struct GummyDiceApp: App {
    @UIApplicationDelegateAdaptor(OrientationAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class OrientationAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
        if idiom == .pad {
            return .all
        }
        // Unlock full 4-way tabletop/book rotation when iPhone Duo is unfolded (inner display 669×951 pt)
        // while keeping narrow phones and Duo's folded cover display (466×678 pt) portrait-steady for shake-to-roll.
        let sceneBounds: CGRect
        if #available(iOS 26.0, *) {
            sceneBounds = window?.windowScene?.effectiveGeometry.coordinateSpace.bounds ?? .zero
        } else {
            sceneBounds = window?.windowScene?.coordinateSpace.bounds ?? .zero
        }
        let screenBounds = window?.windowScene?.screen.bounds ?? window?.bounds ?? .zero
        let minSide = max(min(sceneBounds.width, sceneBounds.height), min(screenBounds.width, screenBounds.height))
        let isExpandedPhone = (window?.traitCollection.horizontalSizeClass == .regular) || (minSide >= 540)
        return isExpandedPhone ? .all : .portrait
    }
}
