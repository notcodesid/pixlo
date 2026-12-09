import SwiftUI

struct CameraScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos
    @Environment(Account.self) private var account
    @Environment(GalleryStore.self) private var gallery
    @State private var showsPaywall = false
    @State private var model = CameraModel()
    @State private var showsGrid = false
    // Where the viewfinder was last tapped to focus, in its own coordinates, while the mark shows.
    @State private var focusPoint: CGPoint?

    var body: some View {
        ZStack {
            // Like the system camera: the whole 3:4 picture sits under the top buttons, on black.
            VStack(spacing: 0) {
                viewfinder.padding(.top, 44)
                Spacer(minLength: 0)
            }
            VStack(spacing: 0) {
                ZStack {
                    LevelOverlay(model: model)
                    HStack {
                        compositionButton
                        Spacer()
                        HStack(spacing: 4) {
                            if subscriptions.isAvailable { ProButton() }
                            gridButton
                        }
                    }
                }
                .padding(.horizontal, 8)
                Spacer(minLength: 0)
                controls
            }
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task(id: scenePhase) {
            switch scenePhase {
            case .active:
                if !model.ready { await model.start() }
            case .background: model.stop()
            default: break
            }
        }
        // Like the system camera, the screen stays on while the viewfinder runs.
        .onChange(of: model.ready, initial: true) { _, ready in UIApplication.shared.isIdleTimerDisabled = ready }
        // Signing out or deleting the account, from the gallery, turns the camera off before the
        // sign-up screen replaces it.
        .onChange(of: account.isSignedIn) { _, signedIn in if !signedIn { model.stop() } }
        .task { await model.trackSubjects() }
        .task { await model.trackInterruptions() }
        .task(id: focusPoint) {
            guard focusPoint != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { focusPoint = nil }
        }
        .sensoryFeedback(.selection, trigger: focusPoint) { _, point in point != nil }
        .task(id: model.showsSavedMessage) {
            guard model.showsSavedMessage else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, model.showsSavedMessage else { return }
            model.showsSavedMessage = false
        }
        .task {
            model.onSaved = { [gallery] data, rule in
                Task { await gallery.add(data, rule: rule) }
            }
        }
        .onChange(of: model.savedCount) {
            guard isLimited else { return }
            freePhotos.recordSaved()
            // The 10th free photo is saved: let its "Saved" show, then offer Pro.
            if freePhotos.isUsedUp {
                Task {
                    try? await Task.sleep(for: .seconds(0.8))
                    showsPaywall = true
                }
            }
        }
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .sensoryFeedback(.selection, trigger: showsGrid)
        .sensoryFeedback(.selection, trigger: model.composition)
        .sensoryFeedback(.selection, trigger: model.lens.zoom)
        .sensoryFeedback(.impact(weight: .light), trigger: model.lens.isFront)
        .sensoryFeedback(.success, trigger: model.showsSavedMessage) { _, isShown in isShown }
        .sensoryFeedback(.impact, trigger: model.isAligned) { _, isAligned in isAligned }
        .alert("Pixlo", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
            // Settings only helps when the problem is a permission.
            if model.errorIsPermission {
                Button("Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        } message: { Text(model.error ?? "") }
    }

    // Shows the camera's whole 3:4 frame, so the saved photo is exactly what was framed.
    private var viewfinder: some View {
        GeometryReader { geometry in
            ZStack {
                Color(white: 0.07)
                Group {
                    #if targetEnvironment(simulator)
                    SimulatorPreview()
                    #else
                    CameraPreview(session: model.camera.session)
                    #endif
                    if showsGrid { CompositionGrid() }
                    CompositionOverlay(model: model, showsGrid: showsGrid)
                    FramingOverlay(model: model)
                    if !model.ready {
                        if !model.isCameraDenied { CameraPlaceholder(text: "Opening camera…") }
                    } else if model.isInterrupted {
                        // The picture stands still while something else has the camera.
                        CameraPlaceholder(text: "Camera paused").frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.55))
                    }
                    StyleLabel(model: model)
                    if let focusPoint { FocusMark().position(focusPoint) }
                }
                .allowsHitTesting(false)
                if model.isCameraDenied { CameraDenied() }
            }
            // Tap to focus and expose there, like the system camera.
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard model.ready else { return }
                focusPoint = location
                model.focus(at: CGPoint(x: location.x / max(geometry.size.width, 1), y: location.y / max(geometry.size.height, 1)))
            }
            .animation(.easeOut(duration: 0.15), value: focusPoint)
        }
        .aspectRatio(3.0 / 4, contentMode: .fit)
        .clipped()
        .accessibilityIdentifier("viewfinder")
    }

    // Steps through the compositions the guide can aim for. Yellow once one is chosen over Auto, like
    // the system camera's active settings.
    private var compositionButton: some View {
        Button { model.composition = model.composition.next } label: {
            Text(model.composition.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(model.composition == .auto ? Color.white.opacity(0.8) : Color.yellow)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Composition")
        .accessibilityValue(model.composition.title)
        .accessibilityIdentifier("compositionButton")
    }

    private var gridButton: some View {
        Button { showsGrid.toggle() } label: {
            DoodleHash()
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(width: 20, height: 20)
                .foregroundStyle(showsGrid ? .white : .white.opacity(0.8))
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Composition grid")
        .accessibilityValue(showsGrid ? "On" : "Off")
        .accessibilityIdentifier("gridButton")
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HintView(model: model)
            if model.lens.zooms.count > 1 { ZoomControl(model: model) }
            // Like the system camera: the last photo left of the shutter, which opens the gallery, and
            // the flip button right of it.
            HStack {
                Spacer()
                LastPhotoButton()
                Spacer()
                ShutterButton(model: model, isSaving: model.activity == .saving) {
                    // After the 10 free photos, the shutter opens the paywall instead.
                    if isLimited && freePhotos.isUsedUp { showsPaywall = true } else { Task { await model.takePhoto() } }
                }
                .disabled(!canCapture)
                Spacer()
                ZStack { if model.lens.canFlip { flipButton } }.frame(width: 44, height: 44)
                Spacer()
            }
            ZStack {
                if model.pendingPhoto != nil {
                    ViewThatFits {
                        HStack(spacing: 24) { saveActions }
                        VStack(spacing: 8) { saveActions }
                    }
                    .font(.subheadline.weight(.medium))
                    .buttonStyle(.borderless)
                    .disabled(model.activity != .idle)
                } else if model.showsSavedMessage {
                    Label("Saved", systemImage: "checkmark").font(.footnote)
                }
            }
            .frame(minHeight: 44)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .accessibilityElement(children: .contain)
        }
        .padding(.bottom, 8)
    }

    @ViewBuilder private var saveActions: some View {
        Button("Save again") { Task { await model.retrySave() } }
        Button("Discard", role: .destructive) { model.pendingPhoto = nil }
    }

    private var flipButton: some View {
        Button { Task { await model.flip() } } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 20, weight: .regular))
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!model.ready || model.isSwitching)
        .accessibilityLabel("Switch camera")
        .accessibilityValue(model.lens.isFront ? "Front" : "Back")
        .accessibilityIdentifier("flipButton")
    }

    // Whether the free plan's 10-photo limit applies: purchases work in this build and there's no Pro.
    private var isLimited: Bool { subscriptions.isAvailable && !subscriptions.isPro }

    private var canCapture: Bool {
        model.ready && !model.isInterrupted && !model.isSwitching && model.activity == .idle && model.pendingPhoto == nil
    }
}

private struct ShutterButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let model: CameraModel
    let isSaving: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                ShutterRing(model: model, isSaving: isSaving)
                if isSaving { ProgressView().tint(.white) }
                else { DoodleCircle(seed: 2, isClosed: true).fill(.white.opacity(isEnabled ? 1 : 0.35)).padding(8) }
            }
            .frame(width: 80, height: 80)
            .shadow(color: .black.opacity(0.3), radius: 4)
            .contentShape(Circle())
        }
        .buttonStyle(ShutterPressStyle())
        .accessibilityLabel(isSaving ? "Saving photo" : "Take photo")
        .accessibilityValue(model.isAligned ? "Lined up" : "")
        .accessibilityIdentifier("shutterButton")
    }
}

// Zoom levels like the system camera's: the one in use is yellow and shows its ×. Each sits in a
// hand-drawn circle to match the shutter.
private struct ZoomControl: View {
    let model: CameraModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(model.lens.zooms, id: \.self) { level in
                let isOn = level == model.lens.zoom
                Button { Task { await model.zoom(to: level) } } label: {
                    Text(Self.label(level, isOn: isOn))
                        .font(.system(size: isOn ? 13 : 12, weight: .semibold))
                        .foregroundStyle(isOn ? .yellow : .white)
                        .frame(width: 34, height: 34)
                        .background {
                            DoodleCircle(seed: level * 3, inset: 1)
                                .stroke(isOn ? Color.yellow : .white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        }
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom \(Self.label(level, isOn: true))")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    // ".5", "1", "2" and "5", with a × on the level in use, as the system camera labels them.
    private static func label(_ level: Double, isOn: Bool) -> String {
        let number = level < 1 ? (isOn ? "0.5" : ".5") : String(Int(level))
        return isOn ? number + "×" : number
    }
}

// Fills as the shot gets closer to lined up and turns green once it is. Reads the model itself so
// its frequent updates redraw only the ring.
private struct ShutterRing: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: CameraModel
    let isSaving: Bool

    var body: some View {
        ZStack {
            if isEnabled && model.isAligned {
                ring.stroke(.green, style: line)
            } else if isEnabled && model.hint != nil {
                ring.stroke(.white.opacity(0.3), style: line)
                ring.trim(from: 0, to: model.closeness).stroke(.orange, style: line)
            } else {
                ring.stroke(.white.opacity(isEnabled || isSaving ? 1 : 0.35), style: line)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.closeness)
    }

    // Inset so the wobble and the overlapping end stay inside the button.
    private let ring = DoodleCircle(seed: 1, inset: 3)
    private let line = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
}

// The one next move, above the shutter: an arrow to point the phone toward the subject, arrows out
// or in to move closer or step back, a turn to straighten, then a check. Reads the model itself so
// its frequent updates redraw only the hint.
private struct HintView: View {
    let model: CameraModel

    var body: some View {
        ZStack {
            switch model.hint {
            case .turn(let angle): symbol("arrow.right").rotationEffect(.radians(onScreen(angle)))
            case .closer: symbol("arrow.up.left.and.arrow.down.right")
            case .back: symbol("arrow.down.right.and.arrow.up.left")
            case .straighten(let clockwise): symbol(clockwise ? "rotate.right" : "rotate.left")
            case .linedUp: symbol("checkmark").foregroundStyle(.green)
            case nil: EmptyView()
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityElement()
        .accessibilityLabel(description)
        .accessibilityHidden(model.hint == nil)
    }

    // The hint's direction is in the frame as the photo will be seen. The screen stays upright, so a
    // phone held a quarter turn clockwise shows that frame's right as up.
    private func onScreen(_ angle: Double) -> Double { angle - Double(model.turns) * .pi / 2 }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .semibold))
            .shadow(color: .black.opacity(0.5), radius: 3)
    }

    private var description: String {
        switch model.hint {
        case .turn(let angle): "Point the phone \(Self.direction(onScreen(angle)))"
        case .closer: "Move closer"
        case .back: "Step back"
        case .straighten: "Straighten the phone"
        case .linedUp: "Lined up"
        case nil: ""
        }
    }

    // Screen angles run clockwise from right; names cover eighths of a turn.
    private static func direction(_ angle: Double) -> String {
        let names = ["right", "down and right", "down", "down and left", "left", "up and left", "up", "up and right"]
        let eighth = Int((angle / (.pi / 4)).rounded())
        return names[(eighth % 8 + 8) % 8]
    }
}

private struct ShutterPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// Reads the model itself so subject updates redraw only this overlay.
private struct FramingOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: CameraModel

    var body: some View {
        GeometryReader { geometry in
            if let guide = model.guide {
                // The guide is in the frame as the photo will be seen; the screen stays upright.
                GuideMarks(kind: guide.kind.onScreen(turns: model.turns),
                           subject: guide.subject.onScreen(turns: model.turns).scaled(to: geometry.size),
                           target: guide.target.onScreen(turns: model.turns).scaled(to: geometry.size),
                           isAligned: model.isAligned)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.guide)
        .accessibilityHidden(true)
    }
}

// Reads the model itself so the 30 Hz level updates redraw only the level line.
private struct LevelOverlay: View {
    let model: CameraModel

    var body: some View {
        if let tilt = model.tilt, let lean = model.lean {
            // Turned with the phone's hold, so the line follows the horizon in a sideways hold too.
            LevelIndicator(tilt: lean, isLevel: model.isLevel)
                .rotationEffect(.radians(lean - tilt))
                .shadow(color: .black.opacity(0.4), radius: 2)
                .accessibilityHidden(true)
        }
    }
}

// Where the thing being placed is, in orange until it's there, and where it should sit, in white and
// then green. A subject or an opening has an outline and corner marks. The horizon is a line across
// the frame with a tick at each side to bring it to, and a scene's axis the same turned upright. The
// point leading lines meet at is a small circle with corner marks, and a ring is drawn as its circle.
private struct GuideMarks: View {
    let kind: FramingGuide.Kind
    let subject: CGRect
    let target: CGRect
    let isAligned: Bool

    var body: some View {
        let now = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        let aim = StrokeStyle(lineWidth: isAligned ? 3 : 2.5, lineCap: .round, lineJoin: .round)
        let aimColor = isAligned ? Color.green : .white
        ZStack {
            switch kind {
            case .subject, .point, .ring, .opening:
                if !isAligned {
                    if kind == .point || kind == .ring {
                        // A small circle for a point, and the ring itself for a ring.
                        DoodleCircle(seed: 5, inset: 1).stroke(.orange, style: now)
                            .frame(width: kind == .ring ? subject.width : 30, height: kind == .ring ? subject.height : 30)
                            .position(x: subject.midX, y: subject.midY)
                    } else {
                        DoodleRect(seed: 4).stroke(.orange, style: now)
                            .frame(width: subject.width, height: subject.height)
                            .position(x: subject.midX, y: subject.midY)
                    }
                }
                DoodleCorners(length: min(22, target.width / 4, target.height / 4), seed: 6).stroke(aimColor, style: aim)
                    .frame(width: target.width, height: target.height)
                    .position(x: target.midX, y: target.midY)
            case .horizon:
                if !isAligned {
                    DoodleLine(isUpright: false, seed: 4).stroke(.orange, style: now)
                        .frame(width: max(subject.width - 16, 1), height: 2)
                        .position(x: subject.midX, y: subject.midY)
                }
                ForEach([target.minX + 20, target.maxX - 20], id: \.self) { x in
                    DoodleLine(isUpright: false, seed: 6).stroke(aimColor, style: aim)
                        .frame(width: 28, height: 2)
                        .position(x: x, y: target.midY)
                }
            case .axis:
                if !isAligned {
                    DoodleLine(isUpright: true, seed: 4).stroke(.orange, style: now)
                        .frame(width: 2, height: max(subject.height - 16, 1))
                        .position(x: subject.midX, y: subject.midY)
                }
                ForEach([target.minY + 20, target.maxY - 20], id: \.self) { y in
                    DoodleLine(isUpright: true, seed: 6).stroke(aimColor, style: aim)
                        .frame(width: 2, height: 28)
                        .position(x: target.midX, y: y)
                }
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 2)
    }
}

// Like the system camera's level: the orange line follows the horizon and turns green when level.
private struct LevelIndicator: View {
    let tilt: Double
    let isLevel: Bool

    var body: some View {
        if isLevel {
            Capsule().fill(.green).frame(width: 120, height: 2.5)
        } else {
            ZStack {
                HStack(spacing: 48) {
                    Capsule().frame(width: 36, height: 2)
                    Capsule().frame(width: 36, height: 2)
                }
                .foregroundStyle(.white.opacity(0.6))
                Capsule().fill(.orange).frame(width: 72, height: 2.5)
                    .rotationEffect(.radians(-tilt))
            }
        }
    }
}

// Names the rule the guide is following, at the top of the viewfinder, so the move it asks for makes
// sense to someone who doesn't know the rules. Reads the model itself so a change redraws only this.
private struct StyleLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: CameraModel

    var body: some View {
        VStack {
            if let style = model.style {
                Text(style)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: Capsule())
                    .transition(.opacity)
                    .accessibilityLabel("Composition: \(style)")
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.style)
    }
}

// The yellow square the system camera shows where it was told to focus, hand-drawn like the rest.
private struct FocusMark: View {
    var body: some View {
        DoodleRect(seed: 9)
            .stroke(.yellow, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .frame(width: 76, height: 76)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

// The lines of the composition the guide is aiming for. Reads the model itself so a change of
// lines redraws only this overlay.
private struct CompositionOverlay: View {
    let model: CameraModel
    let showsGrid: Bool

    var body: some View {
        ZStack {
            switch model.lines?.onScreen(turns: model.turns) {
            // The grid button already draws the third lines.
            case .grid(let inset): if !(showsGrid && inset == 1.0 / 3) { CompositionGrid(inset: inset) }
            case .triangles(let falling): GoldenTriangles(falling: falling).stroke(.white.opacity(0.45), lineWidth: 1)
            case .spiral(let left, let top): GoldenSpiral(left: left, top: top).stroke(.white.opacity(0.45), lineWidth: 1)
            case nil: EmptyView()
            }
        }
        .accessibilityHidden(true)
    }
}

// The frame's diagonal, with a line from each other corner meeting it at a right angle.
struct GoldenTriangles: Shape {
    let falling: Bool

    func path(in rect: CGRect) -> Path {
        // Drawn for the diagonal from the top-left corner, then mirrored for the other one.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: falling ? rect.minX + x : rect.maxX - x, y: rect.minY + y) }
        let width = rect.width, height = rect.height
        let foot = width * width / max(width * width + height * height, 1)
        var path = Path()
        path.move(to: point(0, 0))
        path.addLine(to: point(width, height))
        path.move(to: point(width, 0))
        path.addLine(to: point(foot * width, foot * height))
        path.move(to: point(0, height))
        path.addLine(to: point((1 - foot) * width, (1 - foot) * height))
        return path
    }
}

// A golden spiral stretched to the frame, winding into the given corner's quarter, where the subject goes.
struct GoldenSpiral: Shape {
    let left: Bool
    let top: Bool

    func path(in rect: CGRect) -> Path {
        // Quarter circles through a golden rectangle's shrinking squares, each 1/φ the size of the one
        // before: the first fills the left square, and the rest wind in toward the bottom right.
        let phi = (1 + sqrt(5.0)) / 2
        var centerX = 1.0, centerY = 1.0, radius = 1.0
        var points: [(x: Double, y: Double)] = []
        for quarter in 0..<10 {
            for step in 0...12 where quarter == 0 || step > 0 {
                let angle = Double.pi + (Double(quarter) + Double(step) / 12) * Double.pi / 2
                points.append((centerX + radius * cos(angle), centerY + radius * sin(angle)))
            }
            // The next circle is centered along the line to where this one ended.
            let end = Double.pi + Double(quarter + 1) * Double.pi / 2
            let shift = radius - radius / phi
            centerX += shift * cos(end)
            centerY += shift * sin(end)
            radius /= phi
        }
        // The rectangle's long side runs along the frame's, and the spiral is flipped into its corner.
        let isPortrait = rect.height > rect.width
        var path = Path()
        path.addLines(points.map { point in
            var x = point.x / phi, y = point.y
            if isPortrait { swap(&x, &y) }
            if left { x = 1 - x }
            if top { y = 1 - y }
            return CGPoint(x: rect.minX + CGFloat(x) * rect.width, y: rect.minY + CGFloat(y) * rect.height)
        })
        return path
    }
}

private struct CompositionGrid: View {
    var inset: CGFloat = 1.0 / 3

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                for fraction in [inset, 1 - inset] {
                    path.move(to: CGPoint(x: geometry.size.width * fraction, y: 0))
                    path.addLine(to: CGPoint(x: geometry.size.width * fraction, y: geometry.size.height))
                    path.move(to: CGPoint(x: 0, y: geometry.size.height * fraction))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height * fraction))
                }
            }
            .stroke(.white.opacity(0.35), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

private struct CameraPlaceholder: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera").font(.system(size: 28, weight: .light))
            Text(text).font(.subheadline)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

// In place of the picture when the camera isn't allowed: what's wrong and the way to put it right.
private struct CameraDenied: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera").font(.system(size: 28, weight: .light))
            Text("Pixlo needs the camera").font(.headline)
            Text("Allow camera access in Settings to take photos.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                Text("Open Settings")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background { DoodleRect(seed: 7).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .accessibilityIdentifier("openSettingsButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.07))
    }
}

#Preview("Camera") {
    CameraScreen().environment(Subscriptions()).environment(FreePhotos()).environment(Account()).environment(GalleryStore())
}
