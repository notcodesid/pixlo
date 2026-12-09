import Foundation

// Pixlo's legal pages, linked from the sign-up and the paywall.
enum Legal {
    // Terms of Use: Apple's standard licence agreement, which applies when an app doesn't have its own.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    // Pixlo's privacy policy, linked at sign-up and next to subscriptions, as the App Store asks.
    static let privacyURL: URL? = URL(string: "https://pixlo-mocha.vercel.app/privacy")
}
