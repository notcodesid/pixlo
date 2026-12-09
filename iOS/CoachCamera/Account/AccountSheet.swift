import RevenueCat
import RevenueCatUI
import SwiftUI

// The account, opened from the gallery's top bar: a short card at the bottom of the screen, in the same
// two-card style as removing a photo. At the top, who's signed in and the plan: on the free plan, how many
// free photos are left and a button to get Pro; with Pro, which plan and when it renews, and a button to
// manage it. Below that, restore purchases (free plan only), sign out and delete account, then the privacy
// note and the terms. Deleting asks first, from the gallery, once this card has closed.
struct AccountSheet: View {
    @Environment(Account.self) private var account
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos
    @Environment(\.openURL) private var openURL

    let close: () -> Void
    let signOut: () -> Void
    let askDelete: () -> Void

    @State private var showsPrivacy = false
    @State private var showsPaywall = false
    @State private var showsCustomerCenter = false
    @State private var restoring = false
    @State private var restoreMessage: String?

    var body: some View {
        Group {
            if showsPrivacy { privacy } else { card }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .presentCustomerCenter(isPresented: $showsCustomerCenter)
        .alert("Restore purchases", isPresented: Binding(get: { restoreMessage != nil }, set: { if !$0 { restoreMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(restoreMessage ?? "")
        }
    }

    private var card: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    badge
                    VStack(alignment: .leading, spacing: 2) {
                        Text(planName).font(.system(size: 16, weight: .semibold))
                        Text(planDetail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    // Pro offers Manage. On the free plan the paywall only opens once all 10 photos are used,
                    // so Get Pro shows from then on.
                    if subscriptions.isAvailable && (subscriptions.isPro || freePhotos.isUsedUp) {
                        Button(subscriptions.isPro ? "Manage" : "Get Pro") {
                            if subscriptions.isPro { showsCustomerCenter = true } else { showsPaywall = true }
                        }
                        .font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Capsule().fill(subscriptions.isPro ? AccountColors.raised : AccountColors.blue))
                        .accessibilityIdentifier("accountPlanButton")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                if subscriptions.isAvailable && !subscriptions.isPro {
                    row("Restore purchases", busy: restoring, action: restore)
                        .accessibilityIdentifier("accountRestoreButton")
                }
                row("Sign out", action: signOut)
                    .accessibilityIdentifier("accountSignOutButton")
                row("Delete account", color: AccountColors.red, action: askDelete)
                    .accessibilityIdentifier("accountDeleteButton")
            }
            .background(RoundedRectangle(cornerRadius: 22).fill(AccountColors.card))
            HStack(spacing: 18) {
                Button("Privacy") { withAnimation(.snappy(duration: 0.25)) { showsPrivacy = true } }
                Text("·").accessibilityHidden(true)
                Button("Terms") { openURL(Legal.termsURL) }
            }
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.5))
            .padding(.top, 6)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Account")
    }

    // The sign-in provider's mark on a white circle.
    private var badge: some View {
        ZStack {
            Circle().fill(.white)
            if account.provider == .google {
                Image("GoogleG").resizable().scaledToFit().frame(width: 18, height: 18)
            } else {
                Image(systemName: "apple.logo").font(.system(size: 18)).foregroundStyle(.black).offset(y: -1)
            }
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }

    private var planName: String {
        subscriptions.isPro ? "Pixlo Pro" : "Signed in with \(account.providerName)"
    }

    // On the free plan, the photos left; with Pro, the plan and when it renews or ends.
    private var planDetail: String {
        guard subscriptions.isPro else {
            let left = freePhotos.remaining
            return left == 0 ? "All 10 free photos used" : "\(left) of \(FreePhotos.limit) free photos left"
        }
        guard let pro = subscriptions.proEntitlement else { return "Active" }
        let id = pro.productIdentifier
        let plan = id.hasSuffix(".lifetime") ? "Lifetime" : id.hasSuffix(".weekly") ? "Weekly" : id.hasSuffix(".monthly") ? "Monthly" : "Active"
        guard plan != "Lifetime", let date = pro.expirationDate else { return plan }
        return "\(plan) · \(pro.willRenew ? "renews" : "ends") \(Self.day.string(from: date))"
    }

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("d MMMM")
        return formatter
    }()

    private func row(_ title: String, color: Color = .white, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(.white) }
            }
            .font(.system(size: 16))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.1)).frame(height: 1) }
        }
        .disabled(busy)
    }

    private func restore() {
        restoring = true
        Task {
            defer { restoring = false }
            do {
                let isPro = try await subscriptions.restore()
                restoreMessage = isPro ? "Pixlo Pro is back." : "No Pixlo Pro purchase was found for the Apple Account on this iPhone."
            } catch {
                restoreMessage = Subscriptions.message(for: error)
            }
        }
    }

    // What Pixlo keeps about the person, in four lines. The full policy is linked at sign-up and on
    // the paywall.
    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Privacy")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .padding(.bottom, 2)
            line("Photos stay on your phone.", "The guide works on the phone and nothing is uploaded.")
            line("Your account", "is an ID from Apple or Google, kept on this phone. No password, and your email can stay hidden.")
            line("Purchases", "go through Apple. RevenueCat gets that ID and your plan, so Pro follows you.")
            line("No ads, no tracking.", "")
            Button("Done") { withAnimation(.snappy(duration: 0.25)) { showsPrivacy = false } }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(AccountColors.raised))
                .buttonStyle(.plain)
                .padding(.top, 6)
        }
        .font(.system(size: 14))
        .foregroundStyle(.white.opacity(0.75))
        .lineSpacing(3)
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .background(RoundedRectangle(cornerRadius: 22).fill(AccountColors.card))
        .accessibilityIdentifier("accountPrivacy")
    }

    private func line(_ lead: String, _ rest: String) -> some View {
        (Text(lead).bold().foregroundStyle(Color.white) + Text(rest.isEmpty ? "" : " " + rest))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private enum AccountColors {
    static let card = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    static let raised = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    static let red = Color(red: 0xFF / 255, green: 0x69 / 255, blue: 0x61 / 255)
    static let blue = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
}
