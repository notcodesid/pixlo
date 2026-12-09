import GoogleSignIn
import SwiftUI

@main
struct CoachCameraApp: App {
    @Environment(\.scenePhase) private var scenePhase
    // The intro is shown until it has been seen through or skipped once.
    @AppStorage("hasSeenIntro") private var hasSeenIntro = false
    @State private var subscriptions: Subscriptions
    @State private var freePhotos = FreePhotos()
    @State private var account = Account()
    // The account sheet belongs to the gallery's profile button. Launching with -openAccount YES opens
    // it over the camera, for testing until the gallery is in.
    @State private var showsAccount = UserDefaults.standard.bool(forKey: "openAccount")

    init() {
        // RevenueCat is configured before anything reads it.
        Subscriptions.configure()
        _subscriptions = State(initialValue: Subscriptions())
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Sign up first, then the intro once, then the camera.
                if !account.isSignedIn {
                    SignUpScreen().transition(.opacity)
                } else if hasSeenIntro {
                    CameraScreen()
                        .accountSheet(isPresented: $showsAccount)
                        .transition(.opacity)
                } else {
                    IntroScreen { hasSeenIntro = true }.transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: hasSeenIntro)
            .animation(.easeInOut(duration: 0.3), value: account.isSignedIn)
            .environment(subscriptions)
            .environment(freePhotos)
            .environment(account)
            // Google's sign-in sheet returns to the app through its URL scheme.
            .onOpenURL { url in _ = GIDSignIn.sharedInstance.handle(url) }
            .task { await account.checkAppleCredential() }
            .task { await subscriptions.observe() }
            .task(id: scenePhase) {
                if scenePhase == .active { await subscriptions.refresh() }
            }
        }
    }
}
