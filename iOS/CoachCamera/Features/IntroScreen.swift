import AVFoundation
import Photos
import SwiftUI

// Shown once, before the camera: what Pixlo does, in four pages drawn like the app icon, blue crayon
// on white paper. The first opens on a wall of photos the camera pulls back from, with the welcome
// coming in once they settle. The small cameras on the pages sit in a phone, dark like the real screen and in
// its colors, so what's taught here is what's seen there. The last page asks for the camera and for Photos, so
// neither prompt gets in the way of the first shot.
struct IntroScreen: View {
    let onDone: () -> Void
    @State private var page = 0
    @State private var isAsking = false
    @State private var isRevealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLast: Bool { page == IntroPage.allCases.count - 1 }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.white.ignoresSafeArea()
            if page == 0 {
                PhotoWall()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                    .transition(.opacity)
                // The photos fade to white behind the welcome and the button.
                LinearGradient(stops: [.init(color: .white.opacity(0), location: 0),
                                       .init(color: .white.opacity(0.9), location: 0.36),
                                       .init(color: .white, location: 0.55)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 440)
                    .opacity(isRevealed ? 1 : 0)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            pages
        }
        .animation(.easeInOut(duration: 0.35), value: page == 0)
        .animation(.easeOut(duration: 0.6), value: isRevealed)
        .task {
            // The welcome comes in once the photos have settled.
            if !reduceMotion { try? await Task.sleep(for: .seconds(PhotoWall.settleTime - 0.3)) }
            isRevealed = true
        }
    }

    private var pages: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onDone)
                    .font(.body.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44)
                    .opacity(isLast ? 0 : 1)
                    .disabled(isLast)
                    .accessibilityIdentifier("introSkipButton")
            }
            TabView(selection: $page) {
                ForEach(IntroPage.allCases, id: \.rawValue) { item in
                    IntroPageView(page: item, isCurrent: item.rawValue == page)
                        .opacity(item == .welcome && !isRevealed ? 0 : 1)
                        .tag(item.rawValue)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            dots.padding(.vertical, 18).opacity(isRevealed ? 1 : 0)
            Button {
                if isLast { Task { await allow() } } else { withAnimation { page += 1 } }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Intro.ink)
                    if isAsking { ProgressView().tint(.white) } else {
                        Text(isLast ? "Allow and start" : "Next").font(.headline).foregroundStyle(.white)
                    }
                }
                .frame(height: 54)
                .overlay { DoodleRect(seed: 7).stroke(Intro.ink, style: Intro.line) }
                .contentShape(Rectangle())
            }
            .opacity(isRevealed ? 1 : 0)
            .disabled(isAsking || !isRevealed)
            .accessibilityIdentifier("introNextButton")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .foregroundStyle(Intro.ink)
        .preferredColorScheme(.light)
    }

    private var dots: some View {
        HStack(spacing: 10) {
            ForEach(IntroPage.allCases, id: \.rawValue) { item in
                ZStack {
                    if item.rawValue == page {
                        DoodleCircle(seed: Double(item.rawValue), isClosed: true).fill(Intro.ink)
                    } else {
                        DoodleCircle(seed: Double(item.rawValue)).stroke(Intro.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                }
                .frame(width: 10, height: 10)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Page \(page + 1) of \(IntroPage.allCases.count)")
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
    static let line = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
    static let thin = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
}

private enum IntroPage: Int, CaseIterable {
    case welcome, guide, compositions, permissions

    var title: String {
        switch self {
        case .welcome: "Pixlo"
        case .guide: "Line it up"
        case .compositions: "Choose a composition"
        case .permissions: "Two things to allow"
        }
    }

    var text: String {
        switch self {
        case .welcome: "Pixlo helps you frame every shot. It shows where your subject looks best, and tells you when it's lined up."
        case .guide: "The orange box is your subject. The corners are where it looks best. Point the phone the way the arrow shows until the corners turn green."
        case .compositions: "Tap Auto at the top to switch between rule of thirds, golden ratio, golden spiral, diagonals and centered. Pixlo also places horizons, leading lines, symmetry and reflections."
        case .permissions: "The camera, to take photos, and Photos, to save them. Pixlo doesn't send your photos anywhere."
        }
    }
}

private struct IntroPageView: View {
    let page: IntroPage
    let isCurrent: Bool

    var body: some View {
        VStack(spacing: 20) {
            Group {
                switch page {
                case .welcome: Color.clear
                case .guide: GuideDrawing(isCurrent: isCurrent)
                case .compositions: CompositionDrawing(isCurrent: isCurrent)
                case .permissions: PermissionDrawing().scaleEffect(1.25)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                title.accessibilityAddTraits(.isHeader)
                Text(page.text)
                    .font(.body)
                    .foregroundStyle(Color(white: 0.25))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
    }

    // The welcome says "Welcome to Pixlo", with Pixlo underlined twice by hand; the others their title.
    @ViewBuilder private var title: some View {
        if page == .welcome {
            HStack(spacing: 0) {
                Text("Welcome to ").foregroundStyle(Intro.text)
                Text("Pixlo")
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
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine)
        } else {
            Text(page.title).font(.title2.bold())
        }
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

// The camera screen in small, inside a phone: the top bar with the composition's name, the 3:4 picture,
// then the hint and the shutter, laid out as on the real screen. What's drawn in the picture is placed
// by shares of its size.
private struct SmallCamera<Picture: View>: View {
    let hint: String
    var hintAngle = 0.0
    let isLinedUp: Bool
    // The composition button's label, which is yellow once it isn't Auto.
    var composition = "Auto"
    @ViewBuilder let picture: (CGSize) -> Picture

    var body: some View {
        GeometryReader { geometry in
            // The phone is a little narrower than the drawing, so its buttons can stand out at the sides.
            let total = geometry.size, edge = total.width * 0.015, phone = total.width - 2 * edge
            let bezel = phone * 0.035, width = phone - 2 * bezel, size = CGSize(width: width, height: width * 4 / 3)
            let shell = RoundedRectangle(cornerRadius: phone * 0.17, style: .continuous)
            ZStack {
                // The action and volume buttons on the left and the side button on the right, half
                // hidden behind the phone.
                ForEach(Array(Self.buttons.enumerated()), id: \.offset) { _, button in
                    Capsule().fill(Color(white: 0.27))
                        .frame(width: edge * 2, height: total.height * button.height)
                        .position(x: button.isLeft ? edge : total.width - edge, y: total.height * button.middle)
                }
                shell.fill(Color(white: 0.07)).padding(.horizontal, edge)
                shell.strokeBorder(Color(white: 0.4), lineWidth: 1.5).padding(.horizontal, edge)
                VStack(spacing: 0) {
                    topBar(width: width)
                    ZStack {
                        Color(white: 0.17)
                        // A little scenery: a far hill line and a sun.
                        DoodleLine(isUpright: false, seed: 2).stroke(.white.opacity(0.22), style: Intro.thin)
                            .frame(width: size.width, height: 2)
                            .position(x: size.width / 2, y: size.height * 0.7)
                        DoodleCircle(seed: 4).stroke(.white.opacity(0.22), style: Intro.thin)
                            .frame(width: size.width * 0.13, height: size.width * 0.13)
                            .position(x: size.width * 0.84, y: size.height * 0.2)
                        picture(size)
                    }
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    VStack(spacing: width * 0.03) {
                        Image(systemName: hint)
                            .font(.system(size: width * 0.11, weight: .semibold))
                            .rotationEffect(.radians(hintAngle))
                            .foregroundStyle(isLinedUp ? Color.green : .white)
                        ZStack {
                            DoodleCircle(seed: 1, inset: 2).stroke(isLinedUp ? Color.green : .white, style: Intro.thin)
                            DoodleCircle(seed: 2, isClosed: true).fill(.white).padding(width * 0.03)
                        }
                        .frame(width: width * 0.2, height: width * 0.2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: width)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: phone * 0.135, style: .continuous))
                .padding(.vertical, bezel)
            }
        }
        // A screen as tall as an iPhone's, plus the phone around it.
        .aspectRatio(1 / 2.02, contentMode: .fit)
    }

    // Where each button sits down the phone's side, and how long it is, as shares of its height.
    private static var buttons: [(isLeft: Bool, middle: CGFloat, height: CGFloat)] {
        [(true, 0.185, 0.035), (true, 0.265, 0.06), (true, 0.345, 0.06), (false, 0.3, 0.1)]
    }

    // Above the picture: the camera's island, then the composition button and the grid button.
    private func topBar(width: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Capsule().fill(Color(white: 0.13))
                .frame(width: width * 0.3, height: width * 0.085)
                .padding(.top, width * 0.035)
            HStack {
                Text(composition)
                    .font(.system(size: width * 0.055, weight: .semibold))
                    .foregroundStyle(composition == "Auto" ? Color.white.opacity(0.8) : .yellow)
                Spacer()
                DoodleHash().stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: width * 0.07, height: width * 0.07)
            }
            .padding(.horizontal, width * 0.06)
            .padding(.bottom, width * 0.035)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: width * 0.24)
    }
}

// Something drawn in the small picture, in a box given as shares of the picture's size.
private extension View {
    func placed(in box: CGRect, of size: CGSize) -> some View {
        frame(width: box.width * size.width, height: box.height * size.height)
            .position(x: box.midX * size.width, y: box.midY * size.height)
    }
}

// Switches a drawing between its two states for as long as its page is showing, unless motion is
// reduced, in which case it stays in the first.
private struct Loop: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isCurrent: Bool
    let rest: Double
    let hold: Double
    @Binding var isOn: Bool

    func body(content: Content) -> some View {
        content.task(id: isCurrent) {
            isOn = false
            guard isCurrent, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(rest))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.8)) { isOn = true }
                try? await Task.sleep(for: .seconds(hold))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.4)) { isOn = false }
            }
        }
    }
}

// The guide at work: the subject in its orange box, off to one side of the corners, then brought into
// them, which turn green.
private struct GuideDrawing: View {
    let isCurrent: Bool
    @State private var isLinedUp = false

    var body: some View {
        // The arrow points from the corners to the subject, the way to point the phone.
        SmallCamera(hint: isLinedUp ? "checkmark" : "arrow.right", hintAngle: isLinedUp ? 0 : atan2(0.1 * 4, -0.24 * 3), isLinedUp: isLinedUp) { size in
            let target = CGRect(x: 0.5, y: 0.26, width: 0.28, height: 0.54)
            Group {
                DoodlePerson(seed: 1).stroke(.white.opacity(0.9), style: Intro.line).padding(7)
                DoodleRect(seed: 4).stroke(.orange, style: Intro.thin).opacity(isLinedUp ? 0 : 1)
            }
            .placed(in: target, of: size)
            .offset(x: isLinedUp ? 0 : -0.24 * size.width, y: isLinedUp ? 0 : 0.1 * size.height)
            DoodleCorners(length: 12, seed: 6).stroke(isLinedUp ? Color.green : .white, style: Intro.line)
                .placed(in: target, of: size)
        }
        .modifier(Loop(isCurrent: isCurrent, rest: 1.4, hold: 2, isOn: $isLinedUp))
    }
}

// The compositions, one after another, with the rule's name as the real viewfinder shows it.
private struct CompositionDrawing: View {
    let isCurrent: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0
    private let names = ["Rule of thirds", "Golden triangles", "Golden spiral"]
    // What the composition button says for each.
    private let buttons = ["Thirds", "Diagonal", "Spiral"]

    var body: some View {
        SmallCamera(hint: "checkmark", isLinedUp: true, composition: buttons[shown]) { size in
            let lines = Color.white.opacity(0.55)
            ZStack {
                switch shown {
                case 1: GoldenTriangles(falling: false).stroke(lines, style: Intro.thin)
                case 2: GoldenSpiral(left: true, top: false).stroke(lines, style: Intro.thin)
                default:
                    ForEach([1.0 / 3, 2.0 / 3], id: \.self) { share in
                        DoodleLine(isUpright: true, seed: share * 9).stroke(lines, style: Intro.thin)
                            .frame(width: 2, height: size.height).position(x: size.width * share, y: size.height / 2)
                        DoodleLine(isUpright: false, seed: share * 5).stroke(lines, style: Intro.thin)
                            .frame(width: size.width, height: 2).position(x: size.width / 2, y: size.height * share)
                    }
                }
            }
            .transition(.opacity)
            .id(shown)
            let subject = CGRect(x: 0.2, y: 0.3, width: 0.27, height: 0.52)
            DoodlePerson(seed: 1).stroke(.white.opacity(0.9), style: Intro.line).padding(7).placed(in: subject, of: size)
            DoodleCorners(length: 12, seed: 6).stroke(.green, style: Intro.line).placed(in: subject, of: size)
            Text(names[shown])
                .font(.system(size: size.width * 0.07, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, size.width * 0.05)
                .padding(.vertical, size.width * 0.02)
                .background(.black.opacity(0.45), in: Capsule())
                .position(x: size.width / 2, y: size.height * 0.08)
        }
        .task(id: isCurrent) {
            shown = 0
            guard isCurrent, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.4)) { shown = (shown + 1) % names.count }
            }
        }
    }
}

// A camera and a photo, for the two things asked for.
private struct PermissionDrawing: View {
    var body: some View {
        HStack(spacing: 36) {
            ZStack {
                DoodleRect(seed: 2).stroke(Intro.ink, style: Intro.line).frame(width: 104, height: 70).offset(y: 8)
                DoodleRect(seed: 5).stroke(Intro.ink, style: Intro.line).frame(width: 34, height: 14).offset(x: -8, y: -34)
                DoodleCircle(seed: 1).stroke(Intro.ink, style: Intro.line).frame(width: 44, height: 44).offset(y: 8)
                DoodleCircle(seed: 3, isClosed: true).fill(Intro.ink).frame(width: 10, height: 10).offset(x: 36, y: -12)
            }
            .frame(width: 120, height: 110)
            ZStack {
                DoodleRect(seed: 6).stroke(Intro.ink, style: Intro.line).frame(width: 92, height: 76).offset(x: 9, y: -8)
                Rectangle().fill(.white).frame(width: 92, height: 76).offset(x: -5, y: 6)
                DoodleRect(seed: 8).stroke(Intro.ink, style: Intro.line).frame(width: 92, height: 76).offset(x: -5, y: 6)
                DoodleCircle(seed: 2).stroke(Intro.ink, style: Intro.line).frame(width: 16, height: 16).offset(x: -26, y: -12)
                // Two hills.
                Path { path in
                    path.addCurve(through: [CGPoint(x: 8, y: 66), CGPoint(x: 30, y: 40), CGPoint(x: 46, y: 56),
                                            CGPoint(x: 62, y: 34), CGPoint(x: 86, y: 66)])
                }
                .stroke(Intro.ink, style: Intro.line)
                .frame(width: 92, height: 76)
                .offset(x: -5, y: 6)
            }
            .frame(width: 120, height: 110)
        }
    }
}

#Preview("Intro") { IntroScreen {} }
