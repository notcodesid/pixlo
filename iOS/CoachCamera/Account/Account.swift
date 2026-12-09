import AuthenticationServices
import Foundation
import GoogleSignIn
import RevenueCat
import UIKit

// Who's using Pixlo: an Apple or Google account, kept on this device. Signing in also logs that
// account in to RevenueCat, so Pixlo Pro follows the person to a new phone and survives a reinstall.
// There's no Pixlo server: the account's id is the provider's stable id for this person.
@MainActor @Observable
final class Account {
    enum Provider: String {
        case apple, google
    }

    private static let providerKey = "accountProvider"
    private static let userKey = "accountUserID"

    private let defaults: UserDefaults

    private(set) var provider: Provider?
    private(set) var userID: String?

    var isSignedIn: Bool { userID != nil }
    // Said on the sign-up screen after the account was deleted.
    var notice: String?
    @ObservationIgnored private var revocationObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        provider = defaults.string(forKey: Self.providerKey).flatMap(Provider.init(rawValue:))
        userID = provider == nil ? nil : defaults.string(forKey: Self.userKey)
    }

    // Google sign-in needs the app's iOS OAuth client id, as GIDClientID in Info.plist, and its
    // reversed form as a URL scheme. Until both are there, the Google button explains instead.
    static var googleClientID: String? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String, !id.isEmpty else { return nil }
        return id
    }

    /// Finishes Sign in with Apple. A cancelled sheet isn't an error.
    func completeApple(_ result: Result<ASAuthorization, Error>) async throws {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                throw AccountError.unexpected
            }
            await signedIn(.apple, userID: credential.user)
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            throw error
        }
    }

    /// Runs Google's sign-in sheet. A cancelled sheet isn't an error.
    func signInWithGoogle() async throws {
        guard let clientID = Self.googleClientID else { throw AccountError.googleNotSetUp }
        guard let presenter = UIApplication.shared.topViewController else { throw AccountError.unexpected }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let id = result.user.userID else { throw AccountError.unexpected }
            await signedIn(.google, userID: id)
        } catch GIDSignInError.canceled {
            return
        }
    }

    /// Signs out when the person has stopped using Sign in with Apple for Pixlo, in Settings.
    /// Run at launch; a check that can't be made leaves the account as it is.
    // Also signs out if that happens while Pixlo is open.
    func watchAppleRevocation() {
        guard revocationObserver == nil else { return }
        revocationObserver = NotificationCenter.default.addObserver(
            forName: ASAuthorizationAppleIDProvider.credentialRevokedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.provider == .apple else { return }
                Task { await self.signOut() }
            }
        }
    }

    func checkAppleCredential() async {
        guard provider == .apple, let userID else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: userID)
        if state == .revoked || state == .notFound { await signOut() }
    }

    func signOut() async {
        if provider == .google { GIDSignIn.sharedInstance.signOut() }
        provider = nil
        userID = nil
        defaults.removeObject(forKey: Self.providerKey)
        defaults.removeObject(forKey: Self.userKey)
        if Purchases.isConfigured, !Purchases.shared.isAnonymous { _ = try? await Purchases.shared.logOut() }
    }

    // Deletes the account. Pixlo keeps it only on this iPhone, so that's where it's erased, and the
    // purchases go back to an anonymous RevenueCat customer, as before signing in; Pro bought with this
    // Apple Account comes back with Restore. A Google account is also disconnected, which takes back the
    // access Pixlo was given there. Apple keeps its own list of the apps an Apple ID signs in to, which
    // the person changes in Settings: removing Pixlo from it from the app would need a server holding a
    // Sign in with Apple key.
    func deleteAccount() async {
        guard let provider else { return }
        var googleUnreachable = false
        if provider == .google {
            do { try await GIDSignIn.sharedInstance.disconnect() } catch { googleUnreachable = true }
        }
        await signOut()
        switch provider {
        case .apple:
            notice = "Your Pixlo account is deleted. To also remove Pixlo from your Apple ID, open Settings, tap your name, then Sign in with Apple."
        case .google where googleUnreachable:
            notice = "Your Pixlo account is deleted from this iPhone, but Google couldn't be reached. You can remove Pixlo's access at myaccount.google.com, under Security."
        case .google:
            notice = "Your Pixlo account is deleted, and Pixlo no longer has access to your Google account."
        }
    }

    var providerName: String {
        switch provider {
        case .apple: "Apple"
        case .google: "Google"
        case nil: ""
        }
    }

    private func signedIn(_ provider: Provider, userID: String) async {
        self.provider = provider
        self.userID = userID
        defaults.set(provider.rawValue, forKey: Self.providerKey)
        defaults.set(userID, forKey: Self.userKey)
        // RevenueCat's customer becomes this account, keeping purchases made before signing in.
        if Purchases.isConfigured { _ = try? await Purchases.shared.logIn("\(provider.rawValue):\(userID)") }
    }

    /// A message to show for a sign-in error.
    nonisolated static func message(for error: Error) -> String {
        if let error = error as? AccountError { return error.message }
        if let error = error as? ASAuthorizationError {
            switch error.code {
            case .notHandled, .failed, .invalidResponse: return "Sign in with Apple didn’t finish. Please try again."
            default: return "Couldn’t sign in with Apple. Check that you’re signed in to your Apple Account in Settings."
            }
        }
        return error.localizedDescription
    }
}

enum AccountError: Error {
    case googleNotSetUp, unexpected

    var message: String {
        switch self {
        case .googleNotSetUp: return "Google sign-in isn’t set up in this build yet."
        case .unexpected: return "Something went wrong signing in. Please try again."
        }
    }
}

extension UIApplication {
    /// The view controller on top, for SDKs that present their own screens.
    var topViewController: UIViewController? {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
