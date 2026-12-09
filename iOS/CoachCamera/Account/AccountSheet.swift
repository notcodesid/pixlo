import AuthenticationServices
import SafariServices
import StoreKit
import SwiftUI

// The account, opened from the profile button in the gallery: a white sheet that fits what's on it,
// with the person's name and email from the sign-in, their plan, and short centred actions. Privacy and
// Delete account swap in on the same sheet; Done or a swipe down closes it.
extension View {
    /// Shows the account sheet while `isPresented` is true.
    func accountSheet(isPresented: Binding<Bool>) -> some View {
        modifier(AccountSheetPresenter(isPresented: isPresented))
    }
}

private struct AccountSheetPresenter: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(Account.self) private var account
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            AccountSheet()
                .environment(account)
                .environment(subscriptions)
                .environment(freePhotos)
        }
    }
}

struct AccountSheet: View {
    enum Page { case account, privacy, delete }

    @Environment(\.dismiss) private var dismiss
    @Environment(Account.self) private var account
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos

    @State private var page = Page.account
    @State private var height: CGFloat = 420
    @State private var showsPaywall = false
    @State private var showsManage = false
    @State private var showsPolicy = false
    @State private var showsTerms = false
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .account: accountPage
            case .privacy: privacyPage
            case .delete: deletePage
            }
        }
        .transition(.opacity)
        .padding(.bottom, 12)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Sheet.text)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(.white)
        .animation(.snappy(duration: 0.3), value: page)
        .disabled(isBusy)
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .manageSubscriptionsSheet(isPresented: $showsManage)
        .sheet(isPresented: $showsPolicy) { PrivacyPolicyScreen() }
        .sheet(isPresented: $showsTerms) { SafariView(url: Legal.termsURL).ignoresSafeArea() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Account

    private var isPro: Bool { subscriptions.isPro }

    private var accountPage: some View {
        VStack(spacing: 0) {
            header("Account")
            profile.padding(.horizontal, 32).padding(.top, 14)
            if subscriptions.isAvailable && !isPro {
                Button("Get Pro") { showsPaywall = true }
                    .buttonStyle(DoodleButtonStyle(fill: Sheet.ink))
                    .padding(.horizontal, 32)
                    .padding(.top, 16)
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
                row("Terms of use") { showsTerms = true }
                row("Sign out") { Task { await account.signOut() } }
                row("Delete account", color: Sheet.red) { page = .delete }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    private var profile: some View {
        HStack(spacing: 14) {
            Text(initials)
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(Sheet.ink)
                .frame(width: 60, height: 60)
                .background(Sheet.tint, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName).font(.system(size: 19, weight: .heavy)).lineLimit(1)
                Text(account.email ?? providerLine)
                    .font(.system(size: 14))
                    .foregroundStyle(Sheet.gray)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isPro {
                    planNote("Pro · unlimited photos ✦")
                } else if subscriptions.isAvailable {
                    planNote("\(freePhotos.remaining) of \(FreePhotos.limit) free photos left")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func planNote(_ text: String) -> some View {
        Text(text)
            .font(Sheet.hand(19))
            .foregroundStyle(Sheet.ink)
            .rotationEffect(.degrees(-1.5), anchor: .leading)
    }

    private var displayName: String { account.name ?? "You" }

    private var providerLine: String {
        account.provider == .google ? "Signed in with Google" : "Signed in with Apple"
    }

    private var initials: String {
        guard let name = account.name else { return "☺" }
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "☺" : String(letters).uppercased()
    }

    private func restore() {
        isBusy = true
        Task {
            do {
                let isPro = try await subscriptions.restore()
                message = isPro ? "Pro is back. Enjoy!" : "There’s no Pro purchase on this Apple Account to restore."
            } catch {
                message = Subscriptions.message(for: error)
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
                privacyRow("key", "Sign in with Apple or Google", "No password. Your email can stay hidden.")
                privacyRow("bag", "Purchases go through Apple", "RevenueCat only sees an ID and your plan.")
                privacyRow("eye.slash", "No ads, no tracking", "Not now, not later.")
            }
            .padding(.horizontal, 24)
            .padding(.top, 2)
            Text("that’s it, promise")
                .font(Sheet.hand(22))
                .foregroundStyle(Sheet.ink)
                .rotationEffect(.degrees(-2))
                .padding(.top, 12)
            Button("Full privacy policy") { showsPolicy = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Sheet.gray)
                .underline()
                .padding(.top, 10)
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

    // MARK: - Delete

    private var deletePage: some View {
        VStack(spacing: 0) {
            Text("wait a sec")
                .font(Sheet.hand(24))
                .foregroundStyle(Sheet.red)
                .rotationEffect(.degrees(-3))
                .padding(.top, 30)
            Text("Delete your account?")
                .font(.system(size: 26, weight: .heavy))
                .padding(.top, 6)
            Text((Account.deletionEndpoint == nil ? "Pixlo forgets you on this phone." : "Pixlo deletes your account and your Pro record.")
                 + " Photos in your Photos app stay."
                 + (isPro ? " Pixlo Pro keeps billing until you cancel it in Settings." : ""))
                .font(.system(size: 15))
                .foregroundStyle(Sheet.gray)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
                .padding(.horizontal, 28)
            WavingPhoto()
                .frame(width: 190, height: 118)
                .padding(.top, 22)
                .accessibilityHidden(true)
            Text("no hard feelings, come back anytime")
                .font(Sheet.hand(21))
                .foregroundStyle(Sheet.ink)
                .rotationEffect(.degrees(-2))
                .padding(.top, 2)
            Button(action: deleteAccount) {
                if isBusy { ProgressView().tint(.white) } else { Text("Delete account") }
            }
            .buttonStyle(DoodleButtonStyle(fill: Sheet.red))
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .accessibilityIdentifier("confirmDeleteAccount")
            Button("Cancel") { page = .account }
                .font(.system(size: 16, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .padding(.top, 4)
        }
    }

    private func deleteAccount() {
        isBusy = true
        Task {
            do {
                try await account.deleteAccount()
                // Signed out: the app goes back to the sign-up under this sheet.
                dismiss()
            } catch {
                if (error as? ASAuthorizationError)?.code != .canceled { message = Account.message(for: error) }
            }
            isBusy = false
        }
    }

    // MARK: - Pieces

    private func header(_ title: String, back: Bool = false) -> some View {
        ZStack {
            Text(title).font(.system(size: 22, weight: .heavy))
            HStack {
                if back {
                    Button { page = .account } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)) }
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

    private func row(_ title: String, color: Color = Sheet.text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Full privacy policy

// The same words as the policy page the server serves (server/src/policy.js): change both together.
struct PrivacyPolicyScreen: View {
    @Environment(\.dismiss) private var dismiss

    private static let sections: [(String, String)] = [
        ("What Pixlo collects", "Almost nothing. When you sign in with Apple or Google we get an ID for your account, and your name and email if you choose to share them. We keep these on your phone."),
        ("Your photos", "Your photos never leave your phone. The composition guide runs on the phone itself, and Pixlo has no server that receives images."),
        ("Purchases", "Payments are handled by Apple. We use RevenueCat to know whether you have Pro. RevenueCat receives your account ID and your plan, and nothing else."),
        ("Ads and tracking", "Pixlo shows no ads and uses no tracking or analytics that follow you across apps or websites."),
        ("Deleting your data", "Delete your account in Account → Delete account. "
            + (Account.deletionEndpoint == nil ? "Pixlo forgets your account on this phone."
               : "We revoke Pixlo’s access to your Apple sign-in, ask RevenueCat to delete your record, and forget your account on your phone.")
            + " Photos saved to your Photos app stay there."),
        ("Children", "Pixlo is not made for children under 13 and we do not knowingly collect their data."),
        ("Changes", "If this policy changes, we will update the date above and tell you in the app."),
        ("Contact", "Questions? Write to \(Legal.contactEmail)."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("the boring-but-important bit")
                        .font(Sheet.hand(22))
                        .foregroundStyle(Sheet.ink)
                        .rotationEffect(.degrees(-2), anchor: .leading)
                    Text("Privacy Policy").font(.system(size: 30, weight: .heavy)).padding(.top, 4)
                    Text("Last updated \(Legal.policyDate)").font(.system(size: 14)).foregroundStyle(Sheet.gray).padding(.top, 4)
                    ForEach(Self.sections, id: \.0) { title, body in
                        Text(title).font(.system(size: 17, weight: .heavy)).padding(.top, 22)
                        Text(body).font(.system(size: 15)).foregroundStyle(Sheet.body).lineSpacing(3).padding(.top, 6)
                    }
                }
                .foregroundStyle(Sheet.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
            }
            .background(.white)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }.fontWeight(.semibold).foregroundStyle(Sheet.ink)
                }
            }
        }
    }
}

// MARK: - Drawing

// A little photo on legs, waving goodbye and bobbing a little.
private struct WavingPhoto: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waves = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                // Legs and the resting arm, behind the photo.
                StrokeLines(lines: [[(84, 92), (82, 108), (76, 109)], [(106, 92), (108, 108), (114, 109)], [(65, 60), (53, 73)]])
                    .stroke(Sheet.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                // The waving arm turns at the shoulder.
                ZStack(alignment: .topLeading) {
                    StrokeLines(lines: [[(125, 54), (141, 37)]])
                        .stroke(Sheet.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    Circle().fill(.white).overlay(Circle().stroke(Sheet.ink, lineWidth: 3))
                        .frame(width: 7, height: 7).offset(x: 140, y: 31)
                }
                .rotationEffect(.degrees(waves ? 14 : -8), anchor: UnitPoint(x: 125 / 190, y: 54 / 118))
                // The photo: a white frame and the picture, with a face on it.
                DoodleRect(seed: 1.3).fill(.white).frame(width: 60, height: 81).offset(x: 65, y: 12)
                DoodleRect(seed: 1.3).stroke(Sheet.ink, lineWidth: 3).frame(width: 60, height: 81).offset(x: 65, y: 12)
                Rectangle().fill(Sheet.tint).frame(width: 47, height: 51).offset(x: 72, y: 18.5)
                DoodleRect(seed: 2.6).stroke(Sheet.ink, lineWidth: 2.5).frame(width: 47, height: 51).offset(x: 72, y: 18.5)
                Circle().fill(Sheet.ink).frame(width: 5.2, height: 5.2).offset(x: 84.4, y: 38.4)
                Circle().fill(Sheet.ink).frame(width: 5.2, height: 5.2).offset(x: 100.4, y: 38.4)
                Frown().stroke(Sheet.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).frame(width: 12, height: 3).offset(x: 89, y: 51.5)
            }
            .rotationEffect(.degrees(-5), anchor: UnitPoint(x: 0.5, y: 100 / 118))
            .offset(y: waves ? -2 : 0)
            // Motion lines by the waving hand.
            StrokeLines(lines: [[(152, 22), (155, 28), (154, 35)], [(159, 17), (163, 26), (161, 35)]])
                .stroke(Sheet.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        .frame(width: 190, height: 118, alignment: .topLeading)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { waves = true }
        }
    }
}

// Polylines in the view's own points, drawn with a little hand wobble.
private struct StrokeLines: Shape {
    let lines: [[(CGFloat, CGFloat)]]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, line) in lines.enumerated() {
            for (a, b) in zip(line, line.dropFirst()) {
                path.addDoodleLine(from: CGPoint(x: rect.minX + a.0, y: rect.minY + a.1),
                                   to: CGPoint(x: rect.minX + b.0, y: rect.minY + b.1), seed: Double(index) * 1.7 + a.0 * 0.01)
            }
        }
        return path
    }
}

// A small, gentle frown.
private struct Frown: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.6))
        return path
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

// Terms of use in an in-app browser.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private enum Sheet {
    static let ink = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    static let text = Color(red: 0x11 / 255, green: 0x18 / 255, blue: 0x27 / 255)
    static let body = Color(red: 0x37 / 255, green: 0x41 / 255, blue: 0x51 / 255)
    static let gray = Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255)
    static let tint = Color(red: 0xEE / 255, green: 0xF2 / 255, blue: 0xFF / 255)
    static let red = Color(red: 0xE5 / 255, green: 0x34 / 255, blue: 0x2B / 255)

    static func hand(_ size: CGFloat) -> Font { .custom("Caveat-Bold", fixedSize: size) }
}

#Preview {
    Color.black.accountSheet(isPresented: .constant(true))
        .environment(Account())
        .environment(Subscriptions())
        .environment(FreePhotos())
}
