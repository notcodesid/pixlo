import AuthenticationServices
import SwiftUI

// The first screen: a wall of photos pulls back and settles, then the welcome and the Apple and Google
// sign-up buttons come in at the bottom. The buttons keep Apple's and Google's own look; the doodles
// stay around them.
struct SignUpScreen: View {
    @Environment(Account.self) private var account
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRevealed = false
    @State private var isBusy = false
    @State private var message: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            PhotoWall()
                .ignoresSafeArea()
                .accessibilityHidden(true)
            LinearGradient(stops: [.init(color: .white.opacity(0), location: 0),
                                   .init(color: .white.opacity(0.9), location: 0.36),
                                   .init(color: .white, location: 0.55)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 440)
                .opacity(isRevealed ? 1 : 0)
                .animation(.easeOut(duration: 0.6), value: isRevealed)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 12) {
                heading.revealed(isRevealed, order: 1)
                startHere.revealed(isRevealed, order: 2)
                appleButton.revealed(isRevealed, order: 3)
                googleButton.revealed(isRevealed, order: 4)
                legal.revealed(isRevealed, order: 5)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .disabled(isBusy || !isRevealed)
        }
        .background(Color.white.ignoresSafeArea())
        .foregroundStyle(Welcome.text)
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .task {
            // The sign-up comes in once the photos have settled.
            if !reduceMotion { try? await Task.sleep(for: .seconds(PhotoWall.settleTime - 0.3)) }
            isRevealed = true
        }
        // Sign-in errors, and the note after an account was deleted.
        .alert(account.notice != nil ? "Account deleted" : "Pixlo", isPresented: Binding(
            get: { message != nil || account.notice != nil },
            set: { if !$0 { (message, account.notice) = (nil, nil) } }
        )) {
            Button("OK") { (message, account.notice) = (nil, nil) }
        } message: { Text(account.notice ?? message ?? "") }
    }

    private var heading: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                Text("Welcome to ")
                Text("Pixlo")
                    .foregroundStyle(Welcome.ink)
                    .overlay(alignment: .bottom) {
                        DoodleUnderline()
                            .stroke(Welcome.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .frame(height: 10)
                            .offset(y: 9)
                    }
            }
            .font(.system(size: 30, weight: .heavy))
            .tracking(-0.6)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text("Pixlo helps you frame every shot.")
                .font(.system(size: 15.5))
                .foregroundStyle(Welcome.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.bottom, 2)
    }

    // A handwritten nudge toward the buttons, beside them rather than on them.
    private var startHere: some View {
        HStack(alignment: .bottom, spacing: 6) {
            Spacer()
            StartArrow()
                .stroke(Welcome.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 22, height: 16)
            Text("start here")
                .font(.custom("Caveat-Bold", fixedSize: 22))
                .foregroundStyle(Welcome.ink)
                .rotationEffect(.degrees(-4))
                .padding(.bottom, 4)
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }

    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            request.requestedScopes = []
        } onCompletion: { result in
            Task {
                isBusy = true
                defer { isBusy = false }
                do { try await account.completeApple(result) } catch { message = Account.message(for: error) }
            }
        }
        .signInWithAppleButtonStyle(.black)
        .frame(height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("signInWithAppleButton")
    }

    // Google's light button: white, a thin grey outline, and the G as Google draws it.
    private var googleButton: some View {
        Button {
            Task {
                isBusy = true
                defer { isBusy = false }
                do { try await account.signInWithGoogle() } catch { message = Account.message(for: error) }
            }
        } label: {
            HStack(spacing: 10) {
                Image("GoogleG").resizable().frame(width: 18, height: 18)
                Text("Continue with Google").font(.system(size: 17, weight: .semibold))
            }
            .foregroundStyle(Color(red: 0x1F / 255, green: 0x1F / 255, blue: 0x1F / 255))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(red: 0x74 / 255, green: 0x77 / 255, blue: 0x75 / 255), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("signInWithGoogleButton")
    }

    private var legal: some View {
        return Text(legalText)
            .font(.system(size: 11.5))
            .foregroundStyle(Welcome.gray)
            .tint(Welcome.gray)
            .multilineTextAlignment(.center)
            .padding(.top, 2)
    }
}

// "By continuing, you agree to Pixlo's Terms and Privacy Policy.", with both as links; the privacy
// link is left out until Pixlo has one.
private var legalText: AttributedString {
    var text = AttributedString("By continuing, you agree to Pixlo’s ")
    var terms = AttributedString("Terms")
    terms.link = Legal.termsURL
    terms.underlineStyle = .single
    text += terms
    if let privacyURL = Legal.privacyURL {
        var privacy = AttributedString("Privacy Policy")
        privacy.link = privacyURL
        privacy.underlineStyle = .single
        text += AttributedString(" and ") + privacy
    }
    return text + AttributedString(".")
}

private enum Welcome {
    static let ink = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    static let text = Color(red: 0x0B / 255, green: 0x1A / 255, blue: 0x4A / 255)
    static let gray = Color(red: 0x4B / 255, green: 0x55 / 255, blue: 0x63 / 255)
}

private extension View {
    // Fades and rises into place, each part a moment after the one above it.
    func revealed(_ isRevealed: Bool, order: Int) -> some View {
        opacity(isRevealed ? 1 : 0)
            .offset(y: isRevealed ? 0 : 22)
            .animation(.easeOut(duration: 0.6).delay(Double(order) * 0.09), value: isRevealed)
    }
}

// Two quick strokes under a word, the second shorter, like a pen underlining twice.
private struct DoodleUnderline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addDoodleLine(from: CGPoint(x: rect.minX - 2, y: rect.minY + rect.height * 0.4),
                           to: CGPoint(x: rect.maxX + 2, y: rect.minY + rect.height * 0.2), seed: 2.2)
        path.addDoodleLine(from: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.maxY),
                           to: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.maxY - rect.height * 0.1), seed: 5.1)
        return path
    }
}

// An arrow from the note down to the buttons, leaning left.
private struct StartArrow: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        let tip = point(0.05, 1)
        var path = Path()
        path.addDoodleLine(from: point(1, 0), to: tip, seed: 1.7)
        path.addDoodleLine(from: tip, to: point(0.08, 0.45), seed: 2.9)
        path.addDoodleLine(from: tip, to: point(0.5, 0.95), seed: 4.1)
        return path
    }
}

#Preview {
    SignUpScreen().environment(Account())
}
