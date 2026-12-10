import Foundation
import RevenueCat

// Pixlo Pro through RevenueCat. The products (weekly, monthly, lifetime), the `pixlo_pro` entitlement
// they unlock and the offering that groups them live in the RevenueCat dashboard; the app asks whether
// the entitlement is active and draws its own paywall (`PaywallScreen`) from the offering's prices.
@MainActor @Observable
final class Subscriptions {
    nonisolated static let entitlementID = "pixlo_pro"

    // Debug builds use the Test Store, whose purchases are simulated and never charged; the SDK
    // deliberately crashes a Release build configured with a Test Store key. Release uses the project's
    // App Store key. Both are public keys, made to ship inside the app.
    #if DEBUG
    private static let apiKey: String? = "test_pXeKsHTJlrpfFQknxtcDiSHOozh"
    #else
    private static let apiKey: String? = "appl_ArJmKyELfZZeylbjmwprwgeISbS"
    #endif

    /// Configures the SDK once, at launch, before anything reads `Purchases.shared`.
    static func configure() {
        guard !Purchases.isConfigured, let apiKey, !apiKey.isEmpty else { return }
        #if DEBUG
        Purchases.logLevel = .debug
        #endif
        Purchases.configure(with: Configuration.Builder(withAPIKey: apiKey)
            .with(storeKitVersion: .storeKit2)
            .build())
    }

    /// The latest customer info: cached at launch, then whatever RevenueCat reports after purchases,
    /// restores, renewals and expiries.
    private(set) var customerInfo: CustomerInfo?

    /// Whether purchases can be made in this build.
    var isAvailable: Bool { Purchases.isConfigured }

    /// Whether the customer has Pixlo Pro now, from any of the three products.
    var isPro: Bool { customerInfo?.entitlements[Self.entitlementID]?.isActive == true }

    /// The active Pro entitlement, for showing which plan and when it renews or ends.
    var proEntitlement: EntitlementInfo? { customerInfo?.entitlements.active[Self.entitlementID] }

    /// Follows customer info for as long as the calling task runs. The stream starts with the current
    /// value, so this also loads it at launch.
    func observe() async {
        guard isAvailable else { return }
        for await info in Purchases.shared.customerInfoStream {
            customerInfo = info
        }
    }

    /// Fetches customer info again, such as when the app returns to the foreground. RevenueCat serves it
    /// from its cache when that's recent.
    func refresh() async {
        guard isAvailable else { return }
        do {
            customerInfo = try await Purchases.shared.customerInfo()
        } catch {
            // The cached value stays; the stream delivers the next one.
            print("[Subscriptions] Couldn't refresh customer info: \(Self.message(for: error) ?? "cancelled")")
        }
    }

    /// The current offering from the dashboard, with the weekly, monthly and lifetime packages and their
    /// App Store prices. RevenueCat caches it, so this is quick after the first time.
    func currentOffering() async throws -> Offering? {
        try await Purchases.shared.offerings().current
    }

    /// Buys a package from the current offering, for any purchase made outside the RevenueCat paywall.
    /// Returns whether the customer has Pro afterwards. A cancelled purchase isn't an error.
    @discardableResult
    func purchase(_ package: Package) async throws -> Bool {
        let result = try await Purchases.shared.purchase(package: package)
        customerInfo = result.customerInfo
        return !result.userCancelled && isPro
    }

    /// Restores purchases made with the same Apple Account. Returns whether that brought back Pro.
    @discardableResult
    func restore() async throws -> Bool {
        customerInfo = try await Purchases.shared.restorePurchases()
        return isPro
    }

    /// A message to show for a RevenueCat error, or nil when there's nothing to tell the customer.
    /// Errors without a message of their own get the plain `otherwise`, never RevenueCat's own wording.
    nonisolated static func message(for error: Error, otherwise: String = "Something went wrong. Please try again.") -> String? {
        guard let code = error as? ErrorCode else { return otherwise }
        switch code {
        case .purchaseCancelledError:
            return nil
        case .paymentPendingError:
            return "Your purchase is waiting for approval. Pro unlocks as soon as it goes through."
        case .networkError:
            return "Couldn't reach the App Store. Check your connection and try again."
        case .purchaseNotAllowedError:
            return "Purchases aren't allowed on this device."
        case .productAlreadyPurchasedError:
            return "You already own this. Try Restore Purchases."
        case .storeProblemError:
            return "The App Store had a problem. Please try again in a moment."
        default:
            return otherwise
        }
    }
}
