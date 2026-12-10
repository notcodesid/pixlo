import SafariServices
import StoreKit
import SwiftUI

// Settings, opened from the gear in the gallery: a white sheet that fits what's on it. Pixlo has no
// accounts, so it holds just the plan (free photos left and Unlock Pixlo Pro, or Pro), Restore
// purchases or Manage subscription, Privacy and the Terms. Privacy swaps in on the same sheet.
extension View {
    /// Shows Settings while `isPresented` is true.
    func settingsSheet(isPresented: Binding<Bool>) -> some View {
        modifier(SettingsSheetPresenter(isPresented: isPresented))
    }
}

private struct SettingsSheetPresenter: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            SettingsSheet()
                .environment(subscriptions)
                .environment(freePhotos)
        }
    }
}

struct SettingsSheet: View {
    enum Page { case settings, privacy }

    @Environment(\.dismiss) private var dismiss
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    @State private var page = Page.settings
    @State private var height: CGFloat = 360
    @State private var showsPaywall = false
    @State private var showsManage = false
    @State private var webPage: WebPage?
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .settings: settingsPage
            case .privacy: privacyPage
            }
        }
        .transition(.opacity)
        .padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Sheet.text)
        .environment(\.colorScheme, .light)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(.white)
        .animation(.snappy(duration: 0.3), value: page)
        .disabled(isBusy)
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .manageSubscriptionsSheet(isPresented: $showsManage)
        .sheet(item: $webPage) { page in SafariView(url: page.url).ignoresSafeArea() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Settings

    private var isPro: Bool { subscriptions.isPro }

    private var settingsPage: some View {
        VStack(spacing: 0) {
            header("Settings")
            if subscriptions.isAvailable {
                plan.padding(.horizontal, 32).padding(.top, 16)
            }
            VStack(spacing: 0) {
                if subscriptions.isAvailable {
                    if isPro {
                        row("Manage subscription") { showsManage = true }
                    } else {
                        row("Restore purchases", action: restore)
                    }
                }
                row("Privacy") { page = .privacy }
                row("Terms of use") { webPage = WebPage(url: Legal.termsURL) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    // Free: the photos left, in handwriting, and the button to unlock Pro. Pro: just the note.
    @ViewBuilder private var plan: some View {
        if isPro {
            note("Pixlo Pro · unlimited photos ✦")
        } else {
            VStack(spacing: 14) {
                note(freePhotos.isUsedUp ? "all 10 free photos used" : "\(freePhotos.remaining) of \(FreePhotos.limit) free photos left")
                Button("Unlock Pixlo Pro") { showsPaywall = true }
                    .buttonStyle(DoodleButtonStyle(fill: Sheet.ink))
                    .accessibilityIdentifier("unlockProButton")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Sheet.hand(22))
            .foregroundStyle(Sheet.ink)
            .rotationEffect(.degrees(-1.5))
    }

    private func restore() {
        isBusy = true
        Task {
            do {
                let isPro = try await subscriptions.restore()
                message = isPro ? "Pro is back. Enjoy!" : "No Pixlo Pro purchase was found for this Apple Account."
            } catch {
                message = Subscriptions.message(for: error, otherwise: "Couldn’t restore your purchases. Please try again.")
            }
            isBusy = false
        }
    }

    // MARK: - Privacy

    private var privacyPage: some View {
        VStack(spacing: 0) {
            header("Privacy", back: true)
            VStack(alignment: .leading, spacing: 0) {
                privacyRow("iphone", "Photos stay on your phone", "Nothing gets uploaded, ever.")
                privacyRow("person.crop.circle.badge.xmark", "No account", "Pixlo never asks who you are.")
                privacyRow("bag", "Purchases go through Apple", "RevenueCat only sees which plan you have.")
                privacyRow("eye.slash", "No ads, no tracking", "Not now, not later.")
            }
            .padding(.horizontal, 24)
            .padding(.top, 2)
            Text("that’s it, promise")
                .font(Sheet.hand(22))
                .foregroundStyle(Sheet.ink)
                .rotationEffect(.degrees(-2))
                .padding(.top, 12)
            if let url = Legal.privacyURL {
                Button("Full privacy policy") { webPage = WebPage(url: url) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Sheet.gray)
                    .underline()
                    .padding(.top, 10)
            }
        }
    }

    private func privacyRow(_ symbol: String, _ title: String, _ line: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Sheet.ink)
                .frame(width: 42, height: 42)
                .background(Sheet.tint, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .bold))
                Text(line).font(.system(size: 14)).foregroundStyle(Sheet.gray)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pieces

    private func header(_ title: String, back: Bool = false) -> some View {
        ZStack {
            Text(title).font(.system(size: 22, weight: .heavy))
            HStack {
                if back {
                    Button { page = .settings } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)) }
                        .foregroundStyle(Sheet.ink)
                        .accessibilityLabel("Back")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Sheet.ink)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// A full-width filled button with a hand-drawn outline in the same colour, just off its edges.
private struct DoodleButtonStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(fill, in: RoundedRectangle(cornerRadius: 9))
            .overlay { DoodleRect(seed: 0.8).stroke(fill, style: StrokeStyle(lineWidth: 3, lineCap: .round)).padding(1) }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

// The policy and the terms, in an in-app browser.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct WebPage: Identifiable {
    let url: URL
    var id: URL { url }
}

private enum Sheet {
    static let ink = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    static let text = Color(red: 0x11 / 255, green: 0x18 / 255, blue: 0x27 / 255)
    static let gray = Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255)
    static let tint = Color(red: 0xEE / 255, green: 0xF2 / 255, blue: 0xFF / 255)

    static func hand(_ size: CGFloat) -> Font { .custom("Caveat-Bold", fixedSize: size) }
}

#Preview {
    Color.black.settingsSheet(isPresented: .constant(true))
        .environment(Subscriptions())
        .environment(FreePhotos())
}
