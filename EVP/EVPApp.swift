import AVFoundation
import SwiftUI
import UIKit

/// Orientation lock the player drives. requestGeometryUpdate
/// alone silently fails when the root view controller's
/// supported orientations don't include the target (rotate
/// button in portrait did nothing in testing); the app
/// delegate mask is what iOS actually honours.
final class OrientationLock: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask { Self.mask }
}

@main
struct EVPApp: App {
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    @StateObject private var store = LibraryStore()

    init() {
        // Background audio + PiP playback.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}
