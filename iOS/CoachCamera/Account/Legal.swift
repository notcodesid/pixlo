import Foundation

// Pixlo's legal pages, linked from the sign-up and the paywall.
enum Legal {
    // Terms of Use: Apple's standard licence agreement, which applies when an app doesn't have its own.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    // Pixlo's server (server/ in this repo, a Cloudflare Worker), such as https://pixlo.<name>.workers.dev.
    // Set it once the Worker is deployed: it serves the privacy policy the sign-up, the paywall and the
    // App Store link to, and deletes accounts. Until then, those links are left out and deleting an
    // account only forgets it on the phone.
    static let serverURL: URL? = nil
    static var privacyURL: URL? { serverURL?.appending(path: "privacy") }
    // The full policy is also in the app (Account → Privacy → Full privacy policy), dated and with
    // this address for questions.
    static let contactEmail = "notcodesid@gmail.com"
    static let policyDate = "9 December 2026"
}
