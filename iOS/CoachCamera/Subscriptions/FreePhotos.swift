import Foundation
import Security

// The free plan: 10 photos in all, not per day. Pixlo Pro removes the limit. The count only goes up and
// counts photos that reached the photo library, so a failed save is free. It's kept on this phone twice:
// in `UserDefaults`, and in the keychain, which iOS keeps when the app is deleted, so deleting Pixlo and
// installing it again doesn't bring the free photos back. The higher of the two copies counts.
@MainActor @Observable
final class FreePhotos {
    static let limit = 10
    private static let key = "freePhotosTaken"

    private let defaults: UserDefaults
    private let keychain: KeychainNumber?

    /// Photos saved so far on the free plan's count.
    private(set) var taken: Int

    init(defaults: UserDefaults = .standard, keychain: KeychainNumber? = KeychainNumber(account: "freePhotosTaken")) {
        self.defaults = defaults
        self.keychain = keychain
        taken = max(defaults.integer(forKey: Self.key), keychain?.read() ?? 0)
        // Brings both copies up to the higher one, such as after a reinstall.
        save()
    }

    /// Free photos still left, from 10 down to 0.
    var remaining: Int { max(Self.limit - taken, 0) }

    /// Whether all 10 free photos have been taken.
    var isUsedUp: Bool { remaining == 0 }

    /// Counts a photo that was just saved.
    func recordSaved() {
        taken += 1
        save()
    }

    private func save() {
        defaults.set(taken, forKey: Self.key)
        keychain?.write(taken)
    }
}

// A whole number kept in the keychain as a generic password item, readable once the phone has been
// unlocked after a restart. Keychain items outlive the app: deleting Pixlo leaves them, and Pixlo finds
// them again when it's installed again. An encrypted backup carries them to a restored phone.
struct KeychainNumber {
    let account: String
    private let service = "com.notcodesid.pixlo.count"

    init(account: String) {
        self.account = account
    }

    /// The number, or nil when there's none yet or the keychain can't be read.
    func read() -> Int? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return Int(String(decoding: data, as: UTF8.self))
    }

    /// Stores the number, adding the item the first time.
    func write(_ number: Int) {
        let data = Data(String(number).utf8)
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var new = item
        new[kSecValueData as String] = data
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(new as CFDictionary, nil)
    }

    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
