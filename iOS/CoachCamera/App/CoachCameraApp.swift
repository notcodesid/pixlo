import SwiftUI

@main
struct CoachCameraApp: App {
    // The intro is shown until it has been seen through or skipped once.
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                if hasSeenIntro {
                    CameraScreen().transition(.opacity)
                } else {
                    IntroScreen { hasSeenIntro = true }.transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: hasSeenIntro)
        }
    }
}

