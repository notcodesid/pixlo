import AuthenticationServices
import Foundation
import GoogleSignIn
import Observation
import Security
import UIKit

@Observable
@MainActor
final class AuthStore {
    enum Provider: String, Codable {
        case apple
        case google

        var label: String {
            switch self {
            case .apple: "Apple"
            case .google: "Google"
            }
        }
    }

    struct User: Codable, Equatable {
        let id: String
        let provider: Provider
        let name: String?
        let email: String?

        var displayName: String {
            if let name, !name.isEmpty { return name }
            if let email, !email.isEmpty { return email }
            return "\(provider.label) account"
        }
    }

    private(set) var user: User?
    private(set) var isSigningIn = false
    var errorMessage: String?

    var isSignedIn: Bool { user != nil }

    init() {
        user = Keychain.load(User.self, account: Keychain.currentUserAccount)
    }

    func verifySession() async {
        guard let current = user else { return }
        switch current.provider {
        case .apple:
            let state = await appleCredentialState(for: current.id)
            guard user == current else { return }
            if state == .revoked {
                signOut()
            }
        case .google:
            guard let clientID = configuredGoogleClientID() else { return }
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            do {
                let googleUser = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
                guard user == current else { return }
                let refreshed = User(
                    id: googleUser.userID ?? current.id,
                    provider: .google,
                    name: googleUser.profile?.name ?? current.name,
                    email: googleUser.profile?.email ?? current.email
                )
                if refreshed != current {
                    persist(refreshed)
                }
            } catch {
                guard user == current else { return }
                if !isNetworkError(error) {
                    signOut()
                }
            }
        }
    }

    func handleAppleAuthorization(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                errorMessage = "Could not read Apple ID credential."
                return
            }
            let formatter = PersonNameComponentsFormatter()
            let formattedName = credential.fullName.map { formatter.string(from: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let name = (formattedName?.isEmpty == false) ? formattedName : nil

            // Apple only provides name and email on the first sign-in; reuse any cached profile for this user ID.
            let cached = Keychain.load(User.self, account: Keychain.profileAccount(for: credential.user))
            let signedInUser = User(
                id: credential.user,
                provider: .apple,
                name: name ?? cached?.name,
                email: credential.email ?? cached?.email
            )
            Keychain.save(signedInUser, account: Keychain.profileAccount(for: credential.user))
            persist(signedInUser)

        case .failure(let error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    func signInWithGoogle() async {
        guard !isSigningIn else { return }
        guard let clientID = configuredGoogleClientID() else {
            errorMessage = "Google Sign-In isn't configured yet. Set GIDClientID and its reversed URL scheme in Info.plist."
            return
        }
        guard let presenter = topViewController() else {
            errorMessage = "Unable to present Google Sign-In."
            return
        }

        isSigningIn = true
        defer { isSigningIn = false }

        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            let googleUser = result.user
            let signedInUser = User(
                id: googleUser.userID ?? googleUser.profile?.email ?? UUID().uuidString,
                provider: .google,
                name: googleUser.profile?.name,
                email: googleUser.profile?.email
            )
            persist(signedInUser)
        } catch {
            let nsError = error as NSError
            if nsError.domain == kGIDSignInErrorDomain,
               nsError.code == GIDSignInError.canceled.rawValue {
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    func signOut() {
        if user?.provider == .google {
            GIDSignIn.sharedInstance.signOut()
        }
        Keychain.delete(account: Keychain.currentUserAccount)
        user = nil
    }

    private func persist(_ signedInUser: User) {
        Keychain.save(signedInUser, account: Keychain.currentUserAccount)
        user = signedInUser
    }

    private func configuredGoogleClientID() -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("YOUR_GOOGLE_CLIENT_ID") else { return nil }
        return trimmed
    }

    private func isNetworkError(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let nsError = current {
            if nsError.domain == NSURLErrorDomain {
                return true
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private func appleCredentialState(for userID: String) async -> ASAuthorizationAppleIDProvider.CredentialState {
        await withCheckedContinuation { continuation in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: userID) { state, _ in
                continuation.resume(returning: state)
            }
        }
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var controller = activeScene?.keyWindow?.rootViewController ?? activeScene?.windows.first?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}

private enum Keychain {
    static let service = "com.notcodesid.pixlo.auth"
    static let currentUserAccount = "currentUser"

    static func profileAccount(for appleUserID: String) -> String {
        "appleProfile.\(appleUserID)"
    }

    static func save<T: Encodable>(_ value: T, account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load<T: Decodable>(_ type: T.Type, account: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
