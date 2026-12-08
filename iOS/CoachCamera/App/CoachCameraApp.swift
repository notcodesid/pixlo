import GoogleSignIn
import SwiftUI

@main
struct CoachCameraApp: App {
    // The intro is shown until it has been seen through or skipped once.
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @State private var auth = AuthStore()

    var body: some Scene {
        WindowGroup {
            ZStack {
                if !hasSeenIntro {
                    IntroScreen { hasSeenIntro = true }.transition(.opacity)
                } else if !auth.isSignedIn {
                    SignInScreen(auth: auth).transition(.opacity)
                } else {
                    CameraScreen(auth: auth).transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: hasSeenIntro)
            .animation(.easeInOut(duration: 0.3), value: auth.isSignedIn)
            .onOpenURL { url in
                GIDSignIn.sharedInstance.handle(url)
            }
            .task {
                await auth.verifySession()
            }
        }
    }
}

