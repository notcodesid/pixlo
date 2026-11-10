import SwiftUI

struct CameraScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("aiFraming") private var aiFraming = false
    @AppStorage("aiFramingConsent") private var aiFramingConsent = false
    @State private var model = CameraModel()
    @State private var showsGrid = false
    @State private var showsAIConsent = false
    private let framingService = AppConfiguration.framingService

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
                        if framingService != nil { aiButton }
                        Spacer()
                        gridButton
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
        .task(id: model.visibleWidth) { await model.trackSubjects() }
        .task(id: aiFraming && model.ready) {
            guard aiFraming, model.ready, let framingService else { return }
            await model.planFrames(with: framingService)
        }
        .task(id: model.message) {
            guard let message = model.message else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, model.message == message else { return }
            model.message = nil
        }
        .sensoryFeedback(.selection, trigger: showsGrid)
        .sensoryFeedback(.selection, trigger: aiFraming)
        .sensoryFeedback(.selection, trigger: model.lens.zoom)
        .sensoryFeedback(.impact(weight: .light), trigger: model.lens.isFront)
        .sensoryFeedback(.success, trigger: model.message != nil)
        .sensoryFeedback(.impact, trigger: model.isAligned) { _, isAligned in isAligned }
        .alert("Camera", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } message: { Text(model.error ?? "") }
        .confirmationDialog("Use AI framing?", isPresented: $showsAIConsent, titleVisibility: .visible) {
            Button("Turn on") {
                aiFramingConsent = true
                aiFraming = true
            }
        } message: {
            Text("While the camera is open, Pixlo sends a snapshot of the view to its framing server every few seconds, and a vision model picks the subject and where it should sit. Live video stays on your iPhone.")
        }
    }

    // Shown only when a framing server is configured. Yellow while on, like the system camera's active
    // settings; it pulses while the model looks and turns red if it can't be reached.
    private var aiButton: some View {
        Button {
            if aiFraming { aiFraming = false }
            else if aiFramingConsent { aiFraming = true }
            else { showsAIConsent = true }
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(aiFraming ? (model.planFailed ? Color.red : .yellow) : .white.opacity(0.55))
                .symbolEffect(.pulse, isActive: model.isPlanning)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("AI framing")
        .accessibilityValue(aiFraming ? "On" : "Off")
        .accessibilityIdentifier("aiFramingButton")
    }

    // Shows the camera's whole 3:4 frame, so the saved photo is exactly what was framed. The model is
    // told how much of the frame's width is visible, which is all of it in this shape.
    private var viewfinder: some View {
        GeometryReader { geometry in
            ZStack {
                Color(white: 0.07)
                #if targetEnvironment(simulator)
                SimulatorPreview()
                #else
                CameraPreview(session: model.camera.session)
                #endif
                if showsGrid { CompositionGrid() }
                FramingOverlay(model: model)
                if !model.ready { CameraPlaceholder() }
            }
            .onChange(of: geometry.size, initial: true) { _, size in
                model.visibleWidth = min(1, size.width / max(size.height, 1) * 4 / 3)
            }
        }
        .aspectRatio(3.0 / 4, contentMode: .fit)
        .clipped()
        .allowsHitTesting(false)
    }

    // Floats over the viewfinder; the soft shadow keeps it readable on bright scenes.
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
            // The flip button sits right of the shutter, balanced by an empty slot on the left.
            HStack {
                Spacer()
                Color.clear.frame(width: 44, height: 44)
                Spacer()
                ShutterButton(model: model, isSaving: model.activity == .saving) {
                    Task { await model.takePhoto() }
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
                } else if model.message != nil {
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

    private var canCapture: Bool {
        model.ready && !model.isSwitching && model.activity == .idle && model.pendingPhoto == nil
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
            case .turn(let angle): symbol("arrow.right").rotationEffect(.radians(angle))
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

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .semibold))
            .shadow(color: .black.opacity(0.5), radius: 3)
    }

    private var description: String {
        switch model.hint {
        case .turn(let angle): "Point the phone \(Self.direction(angle))"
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
                GuideMarks(subject: guide.subject.scaled(to: geometry.size),
                           target: guide.target.scaled(to: geometry.size),
                           label: model.plan?.subject,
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
        if let tilt = model.tilt {
            LevelIndicator(tilt: tilt, isLevel: model.isLevel)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .accessibilityHidden(true)
        }
    }
}

// Corner marks where the subject should sit, and the subject's outline until it's there. When the
// vision model chose the subject, its name sits above the outline.
private struct GuideMarks: View {
    let subject: CGRect
    let target: CGRect
    let label: String?
    let isAligned: Bool

    var body: some View {
        ZStack {
            if !isAligned {
                if let label {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .fixedSize()
                        .position(x: subject.midX, y: max(subject.minY - 12, 10))
                }
                DoodleRect(seed: 4)
                    .stroke(.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: subject.width, height: subject.height)
                    .position(x: subject.midX, y: subject.midY)
            }
            DoodleCorners(length: min(22, target.width / 4, target.height / 4), seed: 6)
                .stroke(isAligned ? Color.green : .white,
                        style: StrokeStyle(lineWidth: isAligned ? 3 : 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: target.width, height: target.height)
                .position(x: target.midX, y: target.midY)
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

private struct CompositionGrid: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                for fraction in [CGFloat(1.0 / 3), CGFloat(2.0 / 3)] {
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
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera").font(.system(size: 28, weight: .light))
            Text("Opening camera…").font(.subheadline)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Camera") { CameraScreen() }
