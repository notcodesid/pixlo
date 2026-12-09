import SwiftUI

@main
struct CoachCameraApp: App {
    @Environment(\.scenePhase) private var scenePhase
    // The intro is shown until it has been seen through or skipped once.
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @State private var subscriptions: Subscriptions
    @State private var freePhotos = FreePhotos()
    @State private var gallery = GalleryStore()

    init() {
        // RevenueCat is configured before anything reads it.
        Subscriptions.configure()
        _subscriptions = State(initialValue: Subscriptions())
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // No account: the intro once, then straight to the camera.
                if hasSeenIntro {
                    CameraScreen().transition(.opacity)
                } else {
                    IntroScreen { hasSeenIntro = true }.transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: hasSeenIntro)
            .environment(subscriptions)
            .environment(freePhotos)
            .environment(gallery)
            .task { await subscriptions.observe() }
            .task(id: scenePhase) {
                if scenePhase == .active { await subscriptions.refresh() }
            }
        }
    }
}
