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
    private static let nameKey = "accountName"
    private static let emailKey = "accountEmail"

    // Where a deleted account is also removed from Apple and RevenueCat: Pixlo's server revokes the
    // Sign in with Apple token and deletes the RevenueCat customer, which both need secret keys the app
    // can't hold. Without a server, deleting removes the account from this phone only.
    nonisolated static var deletionEndpoint: URL? { Legal.serverURL?.appending(path: "delete-account") }

    private let defaults: UserDefaults

    private(set) var provider: Provider?
    private(set) var userID: String?
    /// The person's name and email, as the provider shared them. Apple shares them only the first time
    /// someone signs in to Pixlo, so they're kept here; either can be missing.
    private(set) var name: String?
    private(set) var email: String?

    var isSignedIn: Bool { userID != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        provider = defaults.string(forKey: Self.providerKey).flatMap(Provider.init(rawValue:))
        userID = provider == nil ? nil : defaults.string(forKey: Self.userKey)
        name = defaults.string(forKey: Self.nameKey)
        email = defaults.string(forKey: Self.emailKey)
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
            let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }
            await signedIn(.apple, userID: credential.user, name: name, email: credential.email)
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
            await signedIn(.google, userID: id, name: result.user.profile?.name, email: result.user.profile?.email)
        } catch GIDSignInError.canceled {
            return
        }
    }

    /// Signs out when the person has stopped using Sign in with Apple for Pixlo, in Settings.
    /// Run at launch; a check that can't be made leaves the account as it is.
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

    /// Deletes the account: on the server when there is one (Apple's token revoked, the RevenueCat
    /// customer deleted), then on this phone, which signs out. Photos saved to Photos stay there, and the
    /// free photos already taken stay counted, so deleting doesn't give back free photos.
    func deleteAccount() async throws {
        guard let provider, let userID else { return }
        if let endpoint = Self.deletionEndpoint {
            // The server checks the request comes from this person: for Apple with a fresh authorization
            // code (Apple asks the person to confirm once more), for Google with the sign-in's id token.
            let proof = provider == .apple ? ["authorizationCode": try await AppleReauthorization().code()]
                                           : ["idToken": try await Self.googleIDToken()]
            try await Self.requestDeletion(at: endpoint, provider: provider, userID: userID, proof: proof)
        }
        name = nil
        email = nil
        defaults.removeObject(forKey: Self.nameKey)
        defaults.removeObject(forKey: Self.emailKey)
        await signOut()
    }

    private static func googleIDToken() async throws -> String {
        guard let clientID = googleClientID else { throw AccountError.googleNotSetUp }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let user: GIDGoogleUser
        if let current = GIDSignIn.sharedInstance.currentUser {
            user = current
        } else {
            user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
        }
        guard let token = try await user.refreshTokensIfNeeded().idToken?.tokenString else { throw AccountError.unexpected }
        return token
    }

    private static func requestDeletion(at endpoint: URL, provider: Provider, userID: String, proof: [String: String]) async throws {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["provider": provider.rawValue, "userID": userID].merging(proof) { current, _ in current }
        request.httpBody = try JSONEncoder().encode(body)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw AccountError.deletionFailed }
    }

    private func signedIn(_ provider: Provider, userID: String, name: String?, email: String?) async {
        // A different person than last time starts with nothing; the same person keeps what Apple
        // shared before, when it doesn't share it again.
        if userID != defaults.string(forKey: Self.userKey) {
            self.name = nil
            self.email = nil
        }
        self.provider = provider
        self.userID = userID
        if let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { self.name = name }
        if let email, !email.isEmpty { self.email = email }
        defaults.set(provider.rawValue, forKey: Self.providerKey)
        defaults.set(userID, forKey: Self.userKey)
        defaults.set(self.name, forKey: Self.nameKey)
        defaults.set(self.email, forKey: Self.emailKey)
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
    case googleNotSetUp, unexpected, deletionFailed

    var message: String {
        switch self {
        case .googleNotSetUp: return "Google sign-in isn’t set up in this build yet."
        case .unexpected: return "Something went wrong signing in. Please try again."
        case .deletionFailed: return "Couldn’t delete your account right now. Check your connection and try again."
        }
    }
}

// Asks Sign in with Apple once more, for a fresh authorization code the server can revoke with.
@MainActor
private final class AppleReauthorization: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<String, Error>?

    func code() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [ASAuthorizationAppleIDProvider().createRequest()])
            controller.delegate = self
            controller.presentationContextProvider = self
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        if let data = credential?.authorizationCode, let code = String(data: data, encoding: .utf8) {
            continuation?.resume(returning: code)
        } else {
            continuation?.resume(throwing: AccountError.unexpected)
        }
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.topViewController?.view.window ?? ASPresentationAnchor()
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
