import AuthenticationServices
import SwiftUI

struct SignInScreen: View {
    @Bindable var auth: AuthStore

    private static let ink = Color(red: 0, green: 49.0 / 255, blue: 226.0 / 255)

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 260)
                .accessibilityHidden(true)
            Spacer(minLength: 20)
            VStack(spacing: 10) {
                Text("Sign in to Pixlo")
                    .font(.title2.bold())
                    .foregroundStyle(Self.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Sign in with Apple or Google to get started. Your photos stay private on your phone.")
                    .font(.body)
                    .foregroundStyle(Color(white: 0.25))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 32)

            VStack(spacing: 12) {
                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName, .email]
                } onCompletion: { result in
                    auth.handleAppleAuthorization(result)
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .disabled(auth.isSigningIn)
                .accessibilityIdentifier("appleSignInButton")

                Button {
                    Task { await auth.signInWithGoogle() }
                } label: {
                    HStack(spacing: 10) {
                        if auth.isSigningIn {
                            ProgressView().tint(Color(white: 0.15))
                        } else {
                            GoogleMark().frame(width: 20, height: 20)
                            Text("Sign in with Google")
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(Color(white: 0.12))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(white: 0.8), lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(auth.isSigningIn)
                .accessibilityIdentifier("googleSignInButton")
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.ignoresSafeArea())
        .preferredColorScheme(.light)
        .alert("Sign-In", isPresented: Binding(
            get: { auth.errorMessage != nil },
            set: { if !$0 { auth.errorMessage = nil } }
        )) {
            Button("OK") { auth.errorMessage = nil }
        } message: {
            Text(auth.errorMessage ?? "")
        }
    }
}

private struct GoogleMark: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.42
            let strokeWidth = min(size.width, size.height) * 0.18
            let style = StrokeStyle(lineWidth: strokeWidth, lineCap: .butt)

            func arc(_ startDeg: Double, _ endDeg: Double, color: Color) {
                var path = Path()
                path.addArc(center: center, radius: radius, startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
                context.stroke(path, with: .color(color), style: style)
            }

            arc(-45, 45, color: Color(red: 66 / 255, green: 133 / 255, blue: 244 / 255))
            arc(45, 155, color: Color(red: 52 / 255, green: 168 / 255, blue: 83 / 255))
            arc(155, 215, color: Color(red: 251 / 255, green: 188 / 255, blue: 5 / 255))
            arc(215, 315, color: Color(red: 234 / 255, green: 67 / 255, blue: 53 / 255))

            var bar = Path()
            bar.move(to: CGPoint(x: center.x, y: center.y))
            bar.addLine(to: CGPoint(x: center.x + radius + strokeWidth * 0.45, y: center.y))
            context.stroke(bar, with: .color(Color(red: 66 / 255, green: 133 / 255, blue: 244 / 255)), style: style)
        }
        .accessibilityHidden(true)
    }
}
