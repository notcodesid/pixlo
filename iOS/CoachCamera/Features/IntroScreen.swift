import AVFoundation
import Photos
import SwiftUI

// Shown once, before the camera: Pixlo's welcome, about 17 seconds, playing on its own. On blue, the
// letters of Pixlo drop in, corner marks close in around the name and turn green, and the shutter
// flashes. Photos are dealt onto a white table and people are slapped down on it, each boxed in
// orange. A camera card finds a subject, shows where it looks best and turns green once it's lined
// up, and everything pulls into the blue, where the name and "Let's shoot" wait. Skip, top right,
// jumps to the end; with Reduce Motion it starts there. "Let's shoot" asks for the camera and for
// Photos, so neither prompt gets in the way of the first shot, then opens the camera.
//
// The scene is drawn in the design's 390 × 844 points, scaled to the screen's width and centred. Every
// part of it follows one clock, t, in seconds, through keyframes like the design's.
struct IntroScreen: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var isFinished = false
    @State private var isAsking = false

    var body: some View {
        TimelineView(.animation(paused: isFinished)) { timeline in
            let t = time(at: timeline.date)
            ZStack {
                GeometryReader { geo in
                    WelcomeScene(t: t, size: geo.size)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Welcome to Pixlo. Point at anything. Pixlo shows you where it looks best, and tells you when it's lined up.")
                .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    skipButton(at: t)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 4)
                        .padding(.trailing, 16)
                    Spacer(minLength: 0)
                    startButton(at: t)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 56)
                }
            }
            // White status bar on the blue, dark on the white table.
            .preferredColorScheme(t < 2.6 || t >= 14.2 ? .dark : .light)
        }
        .task {
            if reduceMotion { isFinished = true; return }
            start = .now
            try? await Task.sleep(for: .seconds(Welcome.end))
            isFinished = true
        }
    }

    private func time(at date: Date) -> Double {
        if isFinished { return Welcome.end }
        guard let start else { return 0 }
        return min(max(date.timeIntervalSince(start), 0), Welcome.end)
    }

    private func skipButton(at t: Double) -> some View {
        let opacity = W.skip[.opacity, t]
        return Button {
            isFinished = true
        } label: {
            Text("Skip")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Welcome.text.opacity(0.32), in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isFinished ? 0 : opacity)
        .allowsHitTesting(!isFinished && opacity > 0.5)
        .accessibilityHidden(isFinished)
        .accessibilityIdentifier("introSkipButton")
    }

    private func startButton(at t: Double) -> some View {
        let opacity = W.button[.opacity, t]
        return Button {
            Task { await allow() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.white)
                if isAsking { ProgressView().tint(Welcome.ink) } else {
                    Text("Let’s shoot").font(.headline).foregroundStyle(Welcome.ink)
                }
            }
            .frame(height: 54)
            .overlay { DoodleRect(seed: 7).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(opacity)
        .offset(y: W.button[.y, t])
        .disabled(isAsking || opacity < 0.5)
        .accessibilityHidden(opacity < 0.5)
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

// MARK: - The scene

private struct WelcomeScene: View {
    let t: Double
    let size: CGSize

    var body: some View {
        let k = size.width / 390
        let top = (size.height - 844 * k) / 2
        ZStack {
            Color.white
            Welcome.ink.opacity(W.actOne[.opacity, t])
            canvas {
                Table(t: t)
                    .scaleEffect(W.table[.scale, t], anchor: W.tableAnchor)
                    .rotationEffect(.degrees(W.table[.rotation, t]), anchor: W.tableAnchor)
                    .opacity(W.table[.opacity, t])
                Words(t: t)
            }
            // Back to blue: a circle opens from the middle of the table.
            Welcome.ink.mask {
                let radius = W.blue[.radius, t] * k
                Circle()
                    .frame(width: 2 * radius, height: 2 * radius)
                    .position(x: 195 * k, y: 380 * k + top)
            }
            canvas { Ending(t: t) }
            // The shutter's flash.
            Color.white.opacity(W.flash[.opacity, t])
        }
        .frame(width: size.width, height: size.height)
    }

    private func canvas<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .topLeading) { content() }
            .frame(width: 390, height: 844, alignment: .topLeading)
            .scaleEffect(size.width / 390)
            .frame(width: size.width, height: size.height)
    }
}

// Everything on the table, pulled into the middle at the end: the blue opening, the photos, the
// people and the camera card.
private struct Table: View {
    let t: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            ActOne(t: t)
            ForEach(W.prints.indices, id: \.self) { i in PrintView(item: W.prints[i], t: t) }
            ForEach(W.people.indices, id: \.self) { i in PersonView(person: W.people[i], index: i, t: t) }
            CameraCard(t: t)
        }
        .frame(width: 390, height: 844, alignment: .topLeading)
    }
}

// Act one, on blue: a grid, P-i-x-l-o dropping in, 3D things around it, and corner marks that close
// in and turn green.
private struct ActOne: View {
    let t: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            grid
            ForEach(W.openingObjects.indices, id: \.self) { i in ObjectView(object: W.openingObjects[i], t: t) }
            letters
            RevealedUnderline(reveal: W.reveal(t, from: 1.3, for: 0.45), color: .white)
                .frame(width: 188, height: 10)
                .position(x: 195, y: 486)
            ForEach(W.openingCorners.indices, id: \.self) { i in corner(W.openingCorners[i]) }
            Text("lined up!")
                .font(.custom("Caveat-Bold", fixedSize: 34))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(-3))
                .offset(y: W.linedUp[.y, t])
                .opacity(W.linedUp[.opacity, t])
                .position(x: 195, y: 526)
        }
        .frame(width: 390, height: 844, alignment: .topLeading)
        .opacity(W.actOne[.opacity, t])
    }

    private var grid: some View {
        ZStack(alignment: .topLeading) {
            ForEach([130.0, 260.0], id: \.self) { x in
                Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 844).offset(x: x)
            }
            ForEach([281.0, 563.0], id: \.self) { y in
                Rectangle().fill(.white.opacity(0.22)).frame(width: 390, height: 1).offset(y: y)
            }
        }
        .opacity(W.grid[.opacity, t])
    }

    private var letters: some View {
        ZStack {
            ForEach(0..<5, id: \.self) { i in
                let keys = W.letters[i]
                Image("Intro/Letter\(i)")
                    .resizable()
                    .frame(width: 256, height: 120)
                    .shadow(color: Welcome.shadow.opacity(0.3), radius: 9, y: 12)
                    .rotationEffect(.degrees(keys[.rotation, t]), anchor: UnitPoint(x: W.letterAnchors[i], y: 0.7))
                    .offset(y: keys[.y, t])
                    .opacity(keys[.opacity, t])
            }
        }
        .frame(width: 256, height: 120)
        .rotationEffect(.degrees(W.lettersBob[.rotation, t]))
        .offset(y: W.lettersBob[.y, t])
        .position(x: 195, y: 422)
        .accessibilityHidden(true)
    }

    private func corner(_ corner: W.Corner) -> some View {
        let green = min(max((t - 1.6) / 0.12, 0), 1)
        return CornerMark(x: corner.x, y: corner.y, dx: corner.dx, dy: corner.dy, length: 26, seed: corner.seed)
            .stroke(Welcome.whiteToGreen(green), style: StrokeStyle(lineWidth: 2.6 + 0.6 * green, lineCap: .round))
            .frame(width: 390, height: 844)
            .offset(x: corner.keys[.x, t], y: corner.keys[.y, t])
            .opacity(corner.keys[.opacity, t])
    }
}

// A photo with a white border, dealt from the bottom like a card.
private struct PrintView: View {
    let item: W.Print
    let t: Double

    var body: some View {
        let keys = item.keys
        Image("Welcome/\(item.photo)")
            .resizable()
            .scaledToFill()
            .frame(width: item.w, height: item.h)
            .clipped()
            .padding(6)
            .background(.white)
            .shadow(color: Welcome.navy.opacity(0.22), radius: 11, y: 8)
            .scaleEffect(keys[.scale, t])
            .rotationEffect(.degrees(keys[.rotation, t]))
            .offset(x: keys[.x, t], y: keys[.y, t])
            .opacity(keys[.opacity, t])
            .position(x: item.cx, y: item.cy)
    }
}

// A person cut out like a sticker, slapped onto the table, boxed in orange, then pushed aside.
private struct PersonView: View {
    let person: W.Person
    let index: Int
    let t: Double

    var body: some View {
        let keys = person.keys
        let pad = 8.0
        let boxW = person.w - 2 * pad + 6, boxH = person.h - 2 * pad + 6
        ZStack(alignment: .topLeading) {
            Image("Intro/Person\(person.number)")
                .resizable()
                .frame(width: person.w, height: person.h)
                .shadow(color: Welcome.navy.opacity(0.3), radius: 6, y: 6)
            ZStack {
                ForEach(0..<4, id: \.self) { side in
                    let stroke = W.drawn(t, from: person.boxAt + Double(side) * 0.07, for: 0.22, out: 5.7, outFor: 0.2)
                    DoodleSide(width: boxW, height: boxH, side: side, seed: 4 + Double(index))
                        .trim(from: 0, to: stroke.trim)
                        .stroke(Welcome.orange, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .opacity(stroke.opacity)
                }
            }
            .frame(width: boxW, height: boxH)
            .offset(x: pad - 3, y: pad - 3)
        }
        .frame(width: person.w, height: person.h, alignment: .topLeading)
        .rotationEffect(.degrees(keys[.rotation, t]))
        .scaleEffect(keys[.scale, t])
        .offset(x: keys[.x, t], y: keys[.y, t])
        .opacity(keys[.opacity, t])
        .position(x: person.cx, y: person.cy)
    }
}

// A 3D thing that pops in from off to one side, then bobs.
private struct ObjectView: View {
    let object: W.Object
    let t: Double

    var body: some View {
        Image("Intro/\(object.image)")
            .resizable()
            .frame(width: object.w, height: object.h)
            .shadow(color: Welcome.shadow.opacity(0.28), radius: 7, y: 10)
            .rotationEffect(.degrees(object.bob[.rotation, t]))
            .offset(y: object.bob[.y, t])
            .rotationEffect(.degrees(object.enter[.rotation, t]))
            .scaleEffect(object.enter[.scale, t])
            .offset(x: object.enter[.x, t], y: object.enter[.y, t])
            .opacity(object.enter[.opacity, t])
            .position(x: object.cx, y: object.cy)
    }
}

// The camera card: it finds the man, shows where he looks best, follows him there and turns green,
// flashes, and lands on the table as a print.
private struct CameraCard: View {
    let t: Double

    var body: some View {
        let keys = W.card
        let radius = keys[.radius, t], border = keys[.border, t]
        ZStack(alignment: .topLeading) {
            Color(white: 42 / 255)
            photo
            grid
            corners
            arrow
            Text("here!")
                .font(.custom("Caveat-Bold", fixedSize: 30))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .fixedSize()
                .rotationEffect(.degrees(-6))
                .offset(x: 38, y: 58 + W.here[.y, t])
                .opacity(W.here[.opacity, t])
            linedUpPill
                .scaleEffect(W.pill[.scale, t])
                .opacity(W.pill[.opacity, t])
                .frame(width: 300)
                .offset(y: 14)
            Color.white.opacity(W.cardFlash[.opacity, t])
        }
        .frame(width: 300, height: 380, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .background {
            if border > 0.01 {
                RoundedRectangle(cornerRadius: radius + border).fill(.white).padding(-border)
            }
        }
        .shadow(color: Welcome.navy.opacity(0.3), radius: 22, y: 18)
        .scaleEffect(keys[.scale, t])
        .rotationEffect(.degrees(keys[.rotation, t]))
        .offset(x: keys[.x, t], y: keys[.y, t])
        .opacity(keys[.opacity, t])
        .position(x: 195, y: 358)
    }

    // The photo, panned so the man walks into the spot, with the orange box on him.
    private var photo: some View {
        ZStack(alignment: .topLeading) {
            // The photo of the walking man, at full size.
            Image("Intro/Card")
                .resizable()
                .scaledToFill()
                .frame(width: 532, height: 448)
                .clipped()
            ZStack {
                ForEach(0..<4, id: \.self) { side in
                    let stroke = W.drawn(t, from: Welcome.warp(5.0 + Double(side) * 0.1), for: 0.3, out: Welcome.warp(9.62), outFor: 0.18)
                    DoodleSide(width: 75, height: 194, side: side, seed: 4)
                        .trim(from: 0, to: stroke.trim)
                        .stroke(Welcome.orange, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .opacity(stroke.opacity)
                }
            }
            .frame(width: 75, height: 194)
            .offset(x: 274, y: 134)
        }
        .frame(width: 532, height: 448, alignment: .topLeading)
        .offset(x: -161.5 + W.pan[.x, t], y: -34)
    }

    private var grid: some View {
        ZStack(alignment: .topLeading) {
            ForEach([100.0, 200.0], id: \.self) { x in
                Rectangle().fill(.white.opacity(0.55)).frame(width: 1, height: 380).offset(x: x)
            }
            ForEach([126.7, 253.3], id: \.self) { y in
                Rectangle().fill(.white.opacity(0.55)).frame(width: 300, height: 1).offset(y: y)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 1)
        .opacity(W.cardGrid[.opacity, t])
    }

    // Where he looks best: white corner marks that turn green when he's in them.
    private var corners: some View {
        let green = min(max((t - Welcome.warp(9.6)) / 0.1, 0), 1)
        return ZStack {
            ForEach(0..<4, id: \.self) { corner in
                let stroke = W.drawn(t, from: Welcome.warp(6.9 + Double(corner) * 0.08), for: 0.3)
                CornerPair(corner: corner, length: 18.75, seed: 6)
                    .trim(from: 0, to: stroke.trim)
                    .stroke(Welcome.whiteToGreen(green), style: StrokeStyle(lineWidth: 2.5 + 0.5 * green, lineCap: .round))
            }
        }
        .frame(width: 75, height: 194)
        .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
        .offset(x: 62.5, y: 100)
        .opacity(W.cardUI[.opacity, t])
    }

    private var arrow: some View {
        let curve = W.drawn(t, from: Welcome.warp(7.4), for: 0.35, out: Welcome.warp(8.4), outFor: 0.2)
        let head = W.drawn(t, from: Welcome.warp(7.75), for: 0.15, out: Welcome.warp(8.4), outFor: 0.2)
        let style = StrokeStyle(lineWidth: 2.6, lineCap: .round)
        return ZStack {
            ArrowCurve().trim(from: 0, to: curve.trim).stroke(.white, style: style).opacity(curve.opacity)
            ForEach(0..<2, id: \.self) { side in
                ArrowHead(side: side).trim(from: 0, to: head.trim).stroke(.white, style: style).opacity(head.opacity)
            }
        }
        .frame(width: 300, height: 380)
        .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
    }

    private var linedUpPill: some View {
        HStack(spacing: 6) {
            Checkmark()
                .stroke(Welcome.green, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 16, height: 14)
            Text("Lined up")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Welcome.text)
        }
        .padding(.leading, 10)
        .padding(.trailing, 13)
        .frame(height: 30)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }
}

// The three lines along the bottom, over a white fade.
private struct Words: View {
    let t: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white, location: 46.0 / 544)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 390, height: 544)
                .offset(y: 600)
                .opacity(W.wordsFade[.opacity, t])
            headline(lead: nil, prefix: "Point at ", word: "anything.", color: Welcome.ink, keys: W.line1, underlineAt: 4.6)
            headline(lead: "We’ll show you where", prefix: "it looks ", word: "best.", color: Welcome.ink, keys: W.line2, underlineAt: Welcome.warp(6.9))
            headline(lead: "…and tell you when", prefix: "it’s ", word: "lined up.", color: Welcome.green, keys: W.line3, underlineAt: Welcome.warp(10.0))
        }
        .frame(width: 390, height: 844, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func headline(lead: String?, prefix: String, word: String, color: Color, keys: Keys, underlineAt: Double) -> some View {
        VStack(spacing: 0) {
            if let lead { Text(lead) }
            HStack(spacing: 0) {
                Text(prefix)
                Text(word)
                    .overlay(alignment: .bottom) {
                        RevealedUnderline(reveal: W.reveal(t, from: underlineAt, for: 0.4), color: color)
                            .frame(height: 10)
                            .padding(.horizontal, -3)
                            .offset(y: 9)
                    }
            }
        }
        .font(.system(size: 30, weight: .heavy))
        .tracking(-0.8)
        .foregroundStyle(Welcome.text)
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: 358)
        .offset(x: 16, y: 640 + keys[.y, t])
        .opacity(keys[.opacity, t])
    }
}

// Back on blue: the name, the same 3D things around it, and its underline.
private struct Ending: View {
    let t: Double

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(W.endObjects.indices, id: \.self) { i in ObjectView(object: W.endObjects[i], t: t) }
            Image("Intro/Word")
                .resizable()
                .frame(width: 256, height: 120)
                .shadow(color: Welcome.shadow.opacity(0.3), radius: 9, y: 12)
                .rotationEffect(.degrees(W.wordBob[.rotation, t]))
                .offset(y: W.wordBob[.y, t])
                .scaleEffect(W.wordPop[.scale, t])
                .opacity(W.wordPop[.opacity, t])
                .position(x: 195, y: 420)
            RevealedUnderline(reveal: W.reveal(t, from: Welcome.warp(14.65), for: 0.45), color: .white)
                .frame(width: 188, height: 10)
                .position(x: 195, y: 484)
        }
        .frame(width: 390, height: 844, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

// MARK: - Timing

private enum Welcome {
    /// How long the welcome plays, in seconds.
    static let end = 16.8
    // The app icon's blue, and the rest of the guide's colours.
    static let ink = Color(red: 0, green: 49.0 / 255, blue: 226.0 / 255)
    static let text = Color(red: 0x0B / 255, green: 0x1A / 255, blue: 0x4A / 255)
    static let navy = text
    static let shadow = Color(red: 0, green: 10.0 / 255, blue: 60.0 / 255)
    static let greenRGB = (r: 52.0 / 255, g: 199.0 / 255, b: 89.0 / 255)
    static let green = Color(red: greenRGB.r, green: greenRGB.g, blue: greenRGB.b)
    static let orange = Color(red: 1, green: 149.0 / 255, blue: 0)

    // The design was timed in two passes: from 3.95 s the camera card's part runs 2 s later, and
    // from 13 s on (the ending) 0.3 s later. Keyframes are written in the design's own times.
    static func warp(_ t: Double) -> Double { t < 3.95 ? t : (t >= 13 ? t + 0.3 : t + 2) }

    // White, turning to the guide's green as f goes from 0 to 1.
    static func whiteToGreen(_ f: Double) -> Color {
        Color(red: 1 + (greenRGB.r - 1) * f, green: 1 + (greenRGB.g - 1) * f, blue: 1 + (greenRGB.b - 1) * f)
    }
}

// The easing curves, as CSS cubic Béziers.
private enum Ease {
    case linear
    case bezier(Double, Double, Double, Double)

    static let out = Ease.bezier(0.2, 0.8, 0.2, 1)
    static let inOut = Ease.bezier(0.65, 0, 0.35, 1)
    static let easeIn = Ease.bezier(0.55, 0, 0.9, 0.45)
    static let pop = Ease.bezier(0.3, 1.45, 0.5, 1)
    static let sway = Ease.bezier(0.42, 0, 0.58, 1)

    func callAsFunction(_ x: Double) -> Double {
        guard case let .bezier(x1, y1, x2, y2) = self else { return x }
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func curve(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        func slope(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * a + 6 * u * s * (b - a) + 3 * s * s * (1 - b)
        }
        // Newton's method on x(s) = x, then halving if it doesn't settle.
        var s = x
        for _ in 0..<8 {
            let error = curve(s, x1, x2) - x
            if abs(error) < 1e-6 { return curve(s, y1, y2) }
            let d = slope(s, x1, x2)
            if abs(d) < 1e-6 { break }
            s -= error / d
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<30 {
            let value = curve(s, x1, x2)
            if abs(value - x) < 1e-6 { break }
            if value < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return curve(s, y1, y2)
    }
}

private enum Prop: Hashable { case opacity, x, y, scale, rotation, radius, border }

// Keyframes like CSS's: each sets some properties and eases to the next; a property it doesn't set
// carries on from the one before, and before it's first set it has its first value.
private struct Keys {
    private let times: [Double]
    private let values: [[Prop: Double]]
    private let eases: [Ease]

    init(_ spec: [(Double, [Prop: Double], Ease)], warped: Bool = true) {
        var current: [Prop: Double] = [:]
        var frames: [(Double, [Prop: Double], Ease)] = []
        for (time, props, ease) in spec {
            current.merge(props) { _, new in new }
            frames.append((warped ? Welcome.warp(time) : time, current, ease))
        }
        var first: [Prop: Double] = [:]
        for frame in frames {
            for (prop, value) in frame.1 where first[prop] == nil { first[prop] = value }
        }
        var times: [Double] = [], values: [[Prop: Double]] = [], eases: [Ease] = []
        for frame in frames {
            times.append(frame.0)
            values.append(first.merging(frame.1) { _, new in new })
            eases.append(frame.2)
        }
        self.times = times
        self.values = values
        self.eases = eases
    }

    subscript(_ prop: Prop, _ t: Double) -> Double {
        guard let last = times.indices.last else { return 0 }
        if t <= times[0] { return values[0][prop] ?? 0 }
        if t >= times[last] { return values[last][prop] ?? 0 }
        var i = 0
        while i + 1 < last && times[i + 1] <= t { i += 1 }
        let span = times[i + 1] - times[i]
        let f = span > 0 ? eases[i]((t - times[i]) / span) : 1
        let a = values[i][prop] ?? 0, b = values[i + 1][prop] ?? 0
        return a + (b - a) * f
    }
}

private func key(_ t: Double, _ props: [Prop: Double] = [:], _ ease: Ease = .linear) -> (Double, [Prop: Double], Ease) {
    (t, props, ease)
}

// Every part's keyframes, built once.
private enum W {
    struct Object {
        let image: String
        let cx, cy, w, h: Double
        let enter: Keys, bob: Keys
    }
    struct Corner {
        let x, y, dx, dy, seed: Double
        let keys: Keys
    }
    struct Print {
        let photo: String
        let cx, cy, w, h: Double
        let keys: Keys
    }
    struct Person {
        let number: Int
        let cx, cy, w, h: Double
        let boxAt: Double
        let keys: Keys
    }

    // How far a pen stroke is drawn, and how much of it is left as it fades.
    static func drawn(_ t: Double, from start: Double, for duration: Double, out: Double? = nil, outFor outDuration: Double = 0.2) -> (trim: Double, opacity: Double) {
        let trim = Ease.out(min(max((t - start) / duration, 0), 1))
        let opacity = out.map { 1 - min(max((t - $0) / outDuration, 0), 1) } ?? 1
        return (trim, opacity)
    }

    static func reveal(_ t: Double, from start: Double, for duration: Double) -> Double {
        Ease.out(min(max((t - start) / duration, 0), 1))
    }

    // A gentle up and down with a little tilt, swinging every 0.7 s.
    static func bob(_ from: Double, _ to: Double, amplitude: Double, tilt: Double, phase: Int) -> Keys {
        var spec = [key(0, [.y: 0, .rotation: 0])]
        var time = from, k = 0
        while time <= to {
            let sign: Double = (k + phase) % 2 == 0 ? 1 : -1
            spec.append(key(time, [.y: sign * amplitude, .rotation: sign * tilt], .sway))
            time += 0.7
            k += 1
        }
        return Keys(spec)
    }

    static func fade(_ start: Double, _ duration: Double = 0.35, out: Double? = nil, outFor: Double = 0.25, dy: Double = 10, warped: Bool = true) -> Keys {
        var spec = [key(0, [.opacity: 0, .y: dy]), key(start, [:], .out), key(start + duration, [.opacity: 1, .y: 0])]
        if let out { spec += [key(out, [:], .easeIn), key(out + outFor, [.opacity: 0, .y: -dy])] }
        return Keys(spec, warped: warped)
    }

    static func object(_ image: String, _ cx: Double, _ cy: Double, _ w: Double, _ h: Double, rotation: Double,
                       from: (x: Double, y: Double), at start: Double, bobFrom: Double, bobTo: Double, phase: Int) -> Object {
        let enter = Keys([key(0, [.opacity: 0, .x: from.x, .y: from.y, .scale: 0.4, .rotation: rotation + (from.x > 0 ? 30 : -30)]),
                          key(start, [:], .pop),
                          key(start + 0.55, [.opacity: 1, .x: 0, .y: 0, .scale: 1, .rotation: rotation])])
        return Object(image: image, cx: cx, cy: cy, w: w, h: h, enter: enter, bob: bob(bobFrom, bobTo, amplitude: 4, tilt: 2, phase: phase))
    }

    // Act one.
    static let actOne = Keys([key(0, [.opacity: 1]), key(2.57), key(2.6, [.opacity: 0])])
    static let grid = Keys([key(0, [.opacity: 0]), key(0.1, [:], .out), key(0.6, [.opacity: 1])])
    static let openingObjects = [
        object("Camera", 96, 205, 130, 104, rotation: -8, from: (-200, -120), at: 0.8, bobFrom: 1.35, bobTo: 2.6, phase: 0),
        object("PrintA", 306, 232, 92, 104, rotation: 8, from: (200, -110), at: 0.9, bobFrom: 1.45, bobTo: 2.6, phase: 1),
        object("Shutter", 84, 615, 74, 74, rotation: -6, from: (-180, 200), at: 1.0, bobFrom: 1.55, bobTo: 2.6, phase: 1),
        object("Sparkle", 312, 606, 62, 62, rotation: 10, from: (180, 200), at: 1.1, bobFrom: 1.65, bobTo: 2.6, phase: 0),
    ]
    // P, i, x, l, o drop one after another and bounce, each tipping about its own foot.
    static let letterAnchors = [0.2, 0.37, 0.53, 0.65, 0.8]
    private static let letterTilts: [Double] = [-14, 10, -8, 12, -10]
    static let letters: [Keys] = letterTilts.indices.map { i in
        let rotation = letterTilts[i]
        let start = 0.1 + Double(i) * 0.13
        return Keys([key(0, [.opacity: 0, .y: -560, .rotation: rotation]), key(start - 0.01),
                     key(start, [.opacity: 1], .bezier(0.5, 0, 0.9, 0.45)),
                     key(start + 0.36, [.y: 0, .rotation: 0], .out),
                     key(start + 0.5, [.y: -22], .easeIn),
                     key(start + 0.63, [.y: 0])])
    }
    static let lettersBob = bob(1.45, 2.6, amplitude: 3, tilt: 0.8, phase: 0)
    // From the screen's edges to a box around the name.
    private static let cornerSpecs: [(Double, Double, Double, Double, Double, Double, Double)] = [
        (56, 350, 1, 1, -30, -252, 6), (334, 350, -1, 1, 30, -252, 7.3),
        (334, 496, -1, -1, 30, 252, 8.6), (56, 496, 1, -1, -30, 252, 9.9),
    ]
    static let openingCorners: [Corner] = cornerSpecs.map { x, y, dx, dy, ox, oy, seed in
        Corner(x: x, y: y, dx: dx, dy: dy, seed: seed,
               keys: Keys([key(0, [.opacity: 0, .x: ox, .y: oy]), key(0.25, [:], .out), key(0.55, [.opacity: 1]),
                           key(0.8, [:], .inOut), key(1.5, [.x: 0, .y: 0])]))
    }
    static let linedUp = fade(1.8, dy: 8)
    static let flash = Keys([key(0, [.opacity: 0]), key(2.48), key(2.56, [.opacity: 0.95], .out), key(3.0, [.opacity: 0])])

    // Photos dealt from the bottom like cards, spinning into place.
    private static let printSpecs: [(String, Double, Double, Double, Double, Double, Double)] = [
        ("W28", 300, 108, 150, 100, 7, 2.55), ("W11", 26, 330, 140, 105, -11, 2.63), ("W35", 368, 402, 150, 100, 9, 2.71),
        ("W26", 62, 572, 136, 90, 6, 2.79), ("W09", 328, 588, 140, 93, -7, 2.87), ("W13", 214, 112, 120, 81, -3, 2.95),
    ]
    static let prints: [Print] = printSpecs.map { photo, cx, cy, w, h, rotation, start in
        Print(photo: photo, cx: cx, cy: cy, w: w, h: h,
              keys: Keys([key(0, [.opacity: 0, .x: 195 - cx, .y: 980 - cy, .rotation: rotation - 200, .scale: 0.7]),
                          key(start - 0.01), key(start, [.opacity: 1], .bezier(0.15, 0.7, 0.25, 1)),
                          key(start + 0.7, [.x: 0, .y: 0, .rotation: rotation, .scale: 1])]))
    }

    // People slapped down one by one, then pushed to the edges for the camera card. These run on the
    // design's times as they are.
    private static let personSpecs: [(Int, Double, Double, Double, Double, Double, Double, Double, Double)] = [
        (5, 196, 150, 194, 178, -4, 200, 104, -7), (1, 86, 300, 141.5, 206, -7, 22, 322, -10),
        (2, 302, 308, 143.5, 191, 6, 370, 300, 9), (3, 172, 470, 134.5, 216, 4, 22, 572, 2), (4, 300, 500, 154.5, 196, -5, 364, 592, -8),
    ]
    static let people: [Person] = personSpecs.enumerated().map { i, p in
        let (number, cx, cy, w, h, rotation, px, py, pushed) = p
        let start = 3.95 + Double(i) * 0.22
        return Person(number: number, cx: cx, cy: cy, w: w, h: h, boxAt: start + 0.34,
                      keys: Keys([key(0, [.opacity: 0, .x: 0, .y: 0, .scale: 1.9, .rotation: rotation + 12]), key(start - 0.01),
                                  key(start, [.opacity: 1], .bezier(0.6, 0, 0.9, 0.4)),
                                  key(start + 0.2, [.scale: 0.93, .rotation: rotation], .out),
                                  key(start + 0.36, [.scale: 1]),
                                  key(5.8, [:], .inOut),
                                  key(6.5, [.x: px - cx, .y: py - cy, .scale: 0.72, .rotation: pushed])], warped: false))
    }

    // The camera card.
    static let card = Keys([key(0, [.opacity: 0, .x: 0, .y: 560, .rotation: 10, .scale: 1, .radius: 22, .border: 0]),
                            key(3.99), key(4.0, [.opacity: 1], .out),
                            key(4.65, [.x: 0, .y: 0, .rotation: 0, .scale: 1]),
                            key(10.75, [:], .inOut),
                            key(11.35, [.x: 5, .y: -36, .rotation: 5, .scale: 0.42, .radius: 2, .border: 14])])
    static let pan = Keys([key(0, [.x: 0]), key(8.5, [:], .inOut), key(9.6, [.x: -50])])
    static let cardGrid = Keys([key(0, [.opacity: 0]), key(6.6, [:], .out), key(7.0, [.opacity: 1]), key(10.36), key(10.4, [.opacity: 0])])
    static let cardUI = Keys([key(0, [.opacity: 1]), key(10.36), key(10.4, [.opacity: 0])])
    static let here = fade(7.45, 0.3, out: 9.3, outFor: 0.2, dy: 6)
    static let pill = Keys([key(0, [.opacity: 0, .scale: 0.6]), key(9.68, [:], .pop), key(10.0, [.opacity: 1, .scale: 1]),
                            key(10.36), key(10.4, [.opacity: 0])])
    static let cardFlash = Keys([key(0, [.opacity: 0]), key(10.3), key(10.36, [.opacity: 0.9], .out), key(10.7, [.opacity: 0])])

    // The words.
    static let wordsFade = Keys([key(0, [.opacity: 0]), key(2.7), key(3.0, [.opacity: 1])])
    static let line1 = fade(4.15, out: 8.1, outFor: 0.22, warped: false)
    static let line2 = fade(6.4, out: 9.2, outFor: 0.22)
    static let line3 = fade(9.5, out: 10.95, outFor: 0.22)

    // Everything pulls into the middle, and the blue opens.
    static let tableAnchor = UnitPoint(x: 195.0 / 390, y: 380.0 / 844)
    static let table = Keys([key(0, [.scale: 1, .rotation: 0, .opacity: 1]), key(13.25, [:], .easeIn),
                             key(13.9, [.scale: 0.1, .rotation: 30, .opacity: 0])])
    static let blue = Keys([key(0, [.radius: 0]), key(13.5, [:], .easeIn), key(14.25, [.radius: 960])])

    // The ending.
    static let endObjects = [
        object("PrintB", 92, 268, 88, 100, rotation: -10, from: (-180, -100), at: 14.35, bobFrom: 14.9, bobTo: 16.45, phase: 0),
        object("Camera", 298, 262, 124, 100, rotation: 8, from: (180, -100), at: 14.47, bobFrom: 14.9, bobTo: 16.45, phase: 1),
        object("Sparkle", 86, 588, 58, 58, rotation: -12, from: (-160, 160), at: 14.59, bobFrom: 14.9, bobTo: 16.45, phase: 1),
        object("Corner", 306, 580, 62, 62, rotation: 12, from: (160, 160), at: 14.71, bobFrom: 14.9, bobTo: 16.45, phase: 0),
    ]
    static let wordPop = Keys([key(0, [.opacity: 0, .scale: 0.55]), key(14.2, [:], .pop), key(14.7, [.opacity: 1, .scale: 1])])
    static let wordBob = bob(14.8, 16.45, amplitude: 3, tilt: 0.8, phase: 0)
    static let button = fade(15.1, 0.45, dy: 28)
    static let skip = Keys([key(0, [.opacity: 0]), key(0.2), key(0.5, [.opacity: 1]), key(13.9), key(14.1, [.opacity: 0])])
}

// MARK: - Pen strokes

// One side of a box sketched like DoodleRect, so each side can be drawn on in turn.
private struct DoodleSide: Shape {
    let width: CGFloat, height: CGFloat
    let side: Int
    let seed: Double

    func path(in rect: CGRect) -> Path {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: width, y: 0), CGPoint(x: width, y: height), CGPoint(x: 0, y: height)]
        var path = Path()
        path.addDoodleLine(from: corners[side], to: corners[(side + 1) % 4], seed: seed + Double(side) * 2.1, overshoot: 3)
        return path
    }
}

// One corner of DoodleCorners: two short strokes that cross a little at the corner.
private struct CornerPair: Shape {
    let corner: Int
    let length: CGFloat
    let seed: Double

    func path(in rect: CGRect) -> Path {
        let corners: [(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat)] = [
            (rect.minX, rect.minY, 1, 1), (rect.maxX, rect.minY, -1, 1), (rect.maxX, rect.maxY, -1, -1), (rect.minX, rect.maxY, 1, -1),
        ]
        let c = corners[corner]
        let seed = seed + Double(corner) * 1.3
        var path = Path()
        path.addDoodleLine(from: CGPoint(x: c.x - c.dx * 2.5, y: c.y), to: CGPoint(x: c.x + c.dx * length, y: c.y), seed: seed)
        path.addDoodleLine(from: CGPoint(x: c.x, y: c.y - c.dy * 2.5), to: CGPoint(x: c.x, y: c.y + c.dy * length), seed: seed + 0.7)
        return path
    }
}

// A corner mark at a point on the canvas, its strokes running dx and dy away from it.
private struct CornerMark: Shape {
    let x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat
    let length: CGFloat
    let seed: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addDoodleLine(from: CGPoint(x: x - dx * 2.5, y: y), to: CGPoint(x: x + dx * length, y: y), seed: seed)
        path.addDoodleLine(from: CGPoint(x: x, y: y - dy * 2.5), to: CGPoint(x: x, y: y + dy * length), seed: seed + 0.7)
        return path
    }
}

// The arrow from the man to the spot, on the card's 300 × 380 points.
private struct ArrowCurve: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 160, y: 312))
        path.addQuadCurve(to: CGPoint(x: 104, y: 306), control: CGPoint(x: 132, y: 352))
        return path
    }
}

private struct ArrowHead: Shape {
    let side: Int

    func path(in rect: CGRect) -> Path {
        // Along the curve's last stretch, turned back 152° either way.
        let tip = CGPoint(x: 104, y: 306)
        var dx = 104.0 - 132, dy = 306.0 - 352
        let length = hypot(dx, dy)
        dx /= length
        dy /= length
        let angle = (side == 0 ? 152.0 : -152.0) * .pi / 180
        let rx = dx * cos(angle) - dy * sin(angle), ry = dx * sin(angle) + dy * cos(angle)
        var path = Path()
        path.addDoodleLine(from: tip, to: CGPoint(x: 104 + rx * 13, y: 306 + ry * 13), seed: 3.3 + angle)
        return path
    }
}

private struct Checkmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 2, y: rect.minY + 7.5))
        path.addLine(to: CGPoint(x: rect.minX + 6, y: rect.minY + 11.5))
        path.addLine(to: CGPoint(x: rect.minX + 14, y: rect.minY + 2.5))
        return path
    }
}

// The hand-drawn double underline, shown from left to right as the pen moves.
private struct RevealedUnderline: View {
    let reveal: Double
    let color: Color

    var body: some View {
        DoodleUnderline()
            .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .mask(alignment: .leading) {
                Rectangle()
                    .padding(-8)
                    .scaleEffect(x: max(reveal, 0.0001), y: 1, anchor: .leading)
            }
            .opacity(reveal > 0 ? 1 : 0)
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

#Preview { IntroScreen {} }
