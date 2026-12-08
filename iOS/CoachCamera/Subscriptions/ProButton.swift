import RevenueCat
import RevenueCatUI
import SwiftUI

// The camera's Pro button. Without Pro it opens the RevenueCat paywall; with Pro, the Customer Center,
// where the customer can see their plan, restore, change or cancel it, or ask for a refund.
struct ProButton: View {
    @Environment(Subscriptions.self) private var subscriptions
    @State private var showsPaywall = false
    @State private var showsCustomerCenter = false

    var body: some View {
        Button {
            if subscriptions.isPro { showsCustomerCenter = true } else { showsPaywall = true }
        } label: {
            Image(systemName: subscriptions.isPro ? "crown.fill" : "crown")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(subscriptions.isPro ? Color.yellow : .white)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(subscriptions.isPro ? "Pixlo Pro" : "Get Pixlo Pro")
        .accessibilityIdentifier("proButton")
        .sheet(isPresented: $showsPaywall) {
            // Shows the paywall of the current offering, as designed in the dashboard. It makes the
            // purchase or restore itself and shows its own errors; the new customer info also reaches
            // `Subscriptions` through its stream.
            PaywallView(displayCloseButton: true)
                .onPurchaseCompleted { info in
                    if info.entitlements[Subscriptions.entitlementID]?.isActive == true { showsPaywall = false }
                }
                .onRestoreCompleted { info in
                    if info.entitlements[Subscriptions.entitlementID]?.isActive == true { showsPaywall = false }
                }
                .onPurchaseFailure { error in
                    print("[Subscriptions] Purchase failed: \(Subscriptions.message(for: error) ?? "cancelled")")
                }
                .onRestoreFailure { error in
                    print("[Subscriptions] Restore failed: \(Subscriptions.message(for: error) ?? "cancelled")")
                }
        }
        .presentCustomerCenter(isPresented: $showsCustomerCenter)
    }
}
