import Foundation

// Pixlo's legal pages, linked from the sign-up and the paywall.
enum Legal {
    // Terms of Use: Apple's standard licence agreement, which applies when an app doesn't have its own.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    // Pixlo's privacy policy. Set it before release: the App Store asks for it at sign-up and next to
    // subscriptions. Until then, the links to it are left out.
    static let privacyURL: URL? = nil
    // The full policy is also in the app (Account → Privacy → Full privacy policy), dated and with
    // this address for questions.
    static let contactEmail = "notcodesid@gmail.com"
    static let policyDate = "9 December 2026"
}
