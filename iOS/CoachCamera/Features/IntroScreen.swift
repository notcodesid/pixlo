import AVFoundation
import Photos
import SwiftUI

// Shown once, before the camera: a wall of photos the camera pulls back from, then, once they settle,
// "Welcome to Pixlo", what it does, and Start. Start asks for the camera and for Photos, so neither
// prompt gets in the way of the first shot, then opens the camera. How to line up a shot is taught on
// the camera itself, the first time (see CameraScreen's first-shot note).
struct IntroScreen: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRevealed = false
    @State private var isAsking = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.white.ignoresSafeArea()
            PhotoWall()
                .ignoresSafeArea()
                .accessibilityHidden(true)
            // The photos fade to white behind the welcome and the button.
            LinearGradient(stops: [.init(color: .white.opacity(0), location: 0),
                                   .init(color: .white.opacity(0.9), location: 0.36),
                                   .init(color: .white, location: 0.55)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 440)
                .opacity(isRevealed ? 1 : 0)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                welcome
                startButton.padding(.top, 28)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .opacity(isRevealed ? 1 : 0)
            .offset(y: isRevealed ? 0 : 22)
        }
        .animation(.easeOut(duration: 0.6), value: isRevealed)
        .preferredColorScheme(.light)
        .task {
            // The welcome comes in once the photos have settled.
            if !reduceMotion { try? await Task.sleep(for: .seconds(PhotoWall.settleTime - 0.3)) }
            isRevealed = true
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                Text("Welcome to ").foregroundStyle(Intro.text)
                Text("Pixlo")
                    .foregroundStyle(Intro.ink)
                    .overlay(alignment: .bottom) {
                        DoodleUnderline()
                            .stroke(Intro.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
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
            Text("Pixlo helps you frame every shot. It shows where your subject looks best, and tells you when it's lined up.")
                .font(.body)
                .foregroundStyle(Color(white: 0.25))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }

    private var startButton: some View {
        Button {
            Task { await allow() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Intro.ink)
                if isAsking { ProgressView().tint(.white) } else {
                    Text("Start").font(.headline).foregroundStyle(.white)
                }
            }
            .frame(height: 54)
            .overlay { DoodleRect(seed: 7).stroke(Intro.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAsking || !isRevealed)
        .accessibilityIdentifier("introStartButton")
    }

    // Asks for the camera, then for adding to Photos. The camera opens whatever the answers are: it
    // says so itself when it isn't allowed. The simulator's stand-in camera needs no permission.
    private func allow() async {
        isAsking = true
        #if !targetEnvironment(simulator)
        _ = await AVCaptureDevice.requestAccess(for: .video)
        #endif
        _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        onDone()
    }
}

private enum Intro {
    // The app icon's blue.
    static let ink = Color(red: 0, green: 49.0 / 255, blue: 226.0 / 255)
    static let text = Color(red: 0x0B / 255, green: 0x1A / 255, blue: 0x4A / 255)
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

#Preview { IntroScreen {} }
