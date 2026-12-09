import RevenueCatUI
import SwiftUI

// The camera's Pro button. Without Pro it opens the paywall; with Pro, RevenueCat's Customer Center,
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
        // Pixlo's own paywall; it closes itself once Pro is active.
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .presentCustomerCenter(isPresented: $showsCustomerCenter)
    }
}
