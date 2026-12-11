import StoreKit
import SwiftUI

// The camera: the picture in a rounded card from just under the notch to the bottom row, with the
// composition button and the flip button on it. Below it, the last photo, the shutter and the zoom.
// The composition button shrinks the card and shows the compositions under it. The zoom button opens
// the zoom strip, where sliding the shutter zooms; a tap on the shutter always takes the photo.
struct CameraScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(FreePhotos.self) private var freePhotos
    @Environment(GalleryStore.self) private var gallery
    @Environment(\.requestReview) private var requestReview
    @State private var showsPaywall = false
    // Once the paywall has shown, this launch doesn't ask for a rating.
    @State private var hasShownPaywall = false
    // Until the corners first turn green (or a photo is taken), a note on the card says how.
    @AppStorage("hasLinedUpOnce") private var hasLinedUpOnce = false
    @State private var model = CameraModel()
    @State private var showsCompositions = false
    // The white flash on the card when a photo is taken.
    @State private var flashes = false
    // Where the viewfinder was last tapped to focus, in its own coordinates, while the mark shows.
    @State private var focusPoint: CGPoint?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let scale = showsCompositions ? Self.openScale : 1
                ZStack(alignment: .top) {
                    card
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(scale, anchor: .top)
                    if showsCompositions {
                        CompositionPicker(model: model)
                            .padding(.top, geometry.size.height * scale + 14)
                            .transition(.opacity.combined(with: .offset(y: 24)))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            ShutterStrip(model: model, canCapture: canCapture, isSaving: model.activity == .saving, shoot: shoot)
                .frame(height: 100)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 6)
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.86), value: showsCompositions)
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
        .onChange(of: model.hint) { _, hint in if hint == .linedUp { hasLinedUpOnce = true } }
        .animation(.easeOut(duration: 0.3), value: showsFirstShotNote)
        .onChange(of: model.savedCount) {
            guard isLimited else { return }
            freePhotos.recordSaved()
            // The 10th free photo is saved: let it land in the thumbnail, then offer Pro.
            if freePhotos.isUsedUp {
                Task {
                    try? await Task.sleep(for: .seconds(0.8))
                    showsPaywall = true
                }
            }
        }
        .fullScreenCover(isPresented: $showsPaywall) { PaywallScreen() }
        .onChange(of: showsPaywall) { _, shows in if shows { hasShownPaywall = true } }
        .task(id: model.reviewMoments) {
            guard model.reviewMoments > 0, model.reviewPrompt.isDue else { return }
            // Let the photo land in the thumbnail first, and give the 10th free photo's paywall its turn.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, isCalm, model.reviewPrompt.isDue else { return }
            requestReview()
            model.reviewPrompt.recordAsked()
        }
        .sensoryFeedback(.selection, trigger: showsCompositions)
        .sensoryFeedback(.selection, trigger: model.composition)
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

    // How small the card gets while the compositions show under it.
    private static let openScale: CGFloat = 0.77

    private var card: some View {
        ZStack {
            viewfinder
            Color.white.opacity(flashes ? 0.85 : 0).allowsHitTesting(false)
            SceneTip(model: model).allowsHitTesting(false)
            VStack(spacing: 0) {
                LevelOverlay(model: model).frame(height: 44).padding(.top, 8)
                Spacer(minLength: 0)
                if model.pendingPhoto != nil { saveActions.padding(.bottom, 10) }
                if showsFirstShotNote { firstShotNote.padding(.bottom, 4).transition(.opacity) }
                HStack {
                    compositionButton
                    Spacer()
                    HintView(model: model)
                    Spacer()
                    ZStack { if model.lens.canFlip { flipButton } }.frame(width: 44, height: 44)
                }
                .padding(12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // The camera's 3:4 frame fills the card, which is taller and narrower than it, so a little of each
    // side is out of view. The guide and the lines are drawn on the whole frame, so they line up with
    // the picture.
    private var viewfinder: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, geometry.size.height * 0.75)
            let height = width / 0.75
            ZStack {
                Color(white: 0.07)
                Group {
                    #if targetEnvironment(simulator)
                    SimulatorPreview().scaleEffect(model.lens.zoom)
                    #else
                    CameraPreview(session: model.camera.session)
                    #endif
                    CompositionOverlay(model: model)
                    FramingOverlay(model: model)
                    if !model.ready {
                        if !model.isCameraDenied { CameraPlaceholder(text: "Opening camera…") }
                    } else if model.isInterrupted {
                        // The picture stands still while something else has the camera.
                        CameraPlaceholder(text: "Camera paused").frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.55))
                    }
                    if let focusPoint { FocusMark().position(focusPoint) }
                }
                .allowsHitTesting(false)
            }
            .frame(width: width, height: height)
            // Tap to focus and expose there, like the system camera.
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard model.ready else { return }
                focusPoint = location
                model.focus(at: CGPoint(x: location.x / width, y: location.y / height))
            }
            .animation(.easeOut(duration: 0.15), value: focusPoint)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .overlay { if model.isCameraDenied { CameraDenied() } }
        .clipped()
        .accessibilityIdentifier("viewfinder")
    }

    // Opens and closes the compositions under the card. Blue while they show.
    private var compositionButton: some View {
        Button { showsCompositions.toggle() } label: {
            CompositionIcon(composition: model.composition)
                .frame(width: 44, height: 44)
                .background(showsCompositions ? Color.pixloBlue : .black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Composition")
        .accessibilityValue(model.composition.title)
        .accessibilityHint(showsCompositions ? "Hides the compositions" : "Shows the compositions")
        .accessibilityIdentifier("compositionButton")
    }

    private var showsFirstShotNote: Bool {
        !hasLinedUpOnce && model.savedCount == 0 && model.hint != nil && model.hint != .linedUp
    }

    // Taught here rather than in the intro: what the arrow and the corners mean, in the app's handwriting.
    private var firstShotNote: some View {
        Text("follow the arrow until the corners turn green")
            .font(.custom("Caveat-Bold", fixedSize: 21))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.pixloBlue, in: Capsule())
            .rotationEffect(.degrees(-2))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .accessibilityLabel("Point the phone the way the arrow shows until the corners turn green")
    }

    private var flipButton: some View {
        Button { Task { await model.flip() } } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!model.ready || model.isSwitching)
        .accessibilityLabel("Switch camera")
        .accessibilityValue(model.lens.isFront ? "Front" : "Back")
        .accessibilityIdentifier("flipButton")
    }

    // Only when a photo couldn't be saved: it stays here until it's saved or let go.
    private var saveActions: some View {
        HStack(spacing: 20) {
            Button("Save again") { Task { await model.retrySave() } }
            Button("Discard", role: .destructive) { model.pendingPhoto = nil }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .frame(minHeight: 40)
        .background(.black.opacity(0.55), in: Capsule())
        .disabled(model.activity != .idle)
    }

    private func shoot() {
        // After the 10 free photos, the shutter opens the paywall instead.
        if isLimited && freePhotos.isUsedUp { showsPaywall = true; return }
        flashes = true
        withAnimation(.easeOut(duration: 0.45).delay(0.12)) { flashes = false }
        Task { await model.takePhoto() }
    }

    // Whether the free plan's 10-photo limit applies: purchases work in this build and there's no Pro.
    private var isLimited: Bool { subscriptions.isAvailable && !subscriptions.isPro }

    // Nothing else going on: no paywall now or earlier this launch, no error, no photo being taken or
    // waiting to be saved, and the app in front.
    private var isCalm: Bool {
        scenePhase == .active && !showsPaywall && !hasShownPaywall && !(isLimited && freePhotos.isUsedUp)
            && model.error == nil && model.pendingPhoto == nil && model.activity == .idle && !showsCompositions
    }

    private var canCapture: Bool {
        model.ready && !model.isInterrupted && !model.isSwitching && model.activity == .idle && model.pendingPhoto == nil
    }
}

extension Color {
    static let pixloBlue = Color(red: 0, green: 0x31 / 255, blue: 0xE2 / 255)
    // The lighter blue of the zoom strip's dots and the open zoom button, readable on black.
    static let zoomBlue = Color(red: 0x4D / 255, green: 0x7B / 255, blue: 1)
}

// The row under the card: the last photo, the shutter in the middle, and the zoom on the right.
// The zoom button opens the strip: dots appear and the shutter shows arrows. Sliding the shutter then
// zooms from where the zoom was, up to about 3× either way in one slide, and letting go springs it
// back to the middle, keeping the zoom. A touch that barely moves still takes the photo. The strip
// closes on another tap of the zoom button, or by itself after a few seconds untouched.
private struct ShutterStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: CameraModel
    let canCapture: Bool
    let isSaving: Bool
    let shoot: () -> Void
    @State private var isOpen = false
    // How far the shutter is slid, from -1 at the left of its reach to 1 at the right.
    @State private var offset: CGFloat = 0
    @State private var startZoom: Double?
    @State private var isSliding = false
    @State private var isPressed = false
    // Bumped by each touch, so the strip closes a few seconds after the last one.
    @State private var touches = 0
    // How far the shutter slides each way, and how much a full slide zooms: 10^0.5, about 3×.
    private let reach: CGFloat = 70
    private let zoomPerSlide = 0.5

    var body: some View {
        GeometryReader { geometry in
            let middle = geometry.size.width / 2
            let canZoom = model.lens.canZoom
            let shown = isOpen && canZoom
            ZStack {
                ZoomDots(isOpen: shown, from: middle, to: middle + offset * reach)
                    .frame(height: 16)
                    .padding(.horizontal, 64)
                LastPhotoButton()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canZoom {
                    zoomButton(isOpen: shown)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if isSliding {
                    Text(Self.label(model.lens.zoom))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 60, height: 28)
                        .background(.white.opacity(0.94), in: Capsule())
                        .position(x: middle + offset * reach, y: -18)
                        .accessibilityHidden(true)
                }
                shutter(isOpen: shown)
                    .position(x: middle + offset * reach, y: geometry.size.height / 2)
            }
        }
        .task(id: touches) {
            guard isOpen else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !isSliding { setOpen(false) }
        }
        .onChange(of: model.lens.isFront) { setOpen(false) }
        .sensoryFeedback(.selection, trigger: isOpen)
        // A tick at each whole step of zoom while sliding.
        .sensoryFeedback(.selection, trigger: Int(model.lens.zoom.rounded(.down)))
    }

    private func zoomButton(isOpen: Bool) -> some View {
        Button { setOpen(!self.isOpen) } label: {
            Text(Self.label(model.lens.zoom))
                .font(.system(size: 17, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(isOpen ? Color.zoomBlue : .white)
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.ready)
        .accessibilityLabel("Zoom")
        .accessibilityValue(Self.label(model.lens.zoom))
        .accessibilityHint(isOpen ? "Closes the zoom" : "Opens the zoom: slide the shutter to zoom")
        .accessibilityIdentifier("zoomButton")
    }

    // A white ring with a blue middle. The ring fills orange as the shot nears lined up and turns green
    // once it is. With the strip open, arrows in the middle say it slides.
    private func shutter(isOpen: Bool) -> some View {
        let face = ZStack {
            ShutterRing(model: model, isSaving: isSaving)
            Circle()
                .fill(Color.pixloBlue.opacity(canCapture || isSaving ? 1 : 0.4))
                .padding(9)
                .scaleEffect(isPressed && !isSliding && !reduceMotion ? 0.86 : 1)
            if isSaving {
                ProgressView().tint(.white)
            } else {
                SlideArrows()
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 24, height: 12)
                    .opacity(isOpen ? 1 : 0)
            }
        }
        .frame(width: 80, height: 80)
        .contentShape(Circle())
        .animation(.easeOut(duration: 0.12), value: isPressed)
        .animation(.easeOut(duration: 0.2), value: isOpen)

        return face
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if !isPressed { isPressed = true; touches += 1 }
                guard isOpen else { return }
                let dx = value.translation.width
                // Until it has moved a little, the touch is still a tap.
                if !isSliding {
                    guard abs(dx) > 8 else { return }
                    isSliding = true
                    startZoom = model.lens.zoom
                }
                offset = min(1, max(-1, dx / reach))
                model.zoomLive(to: (startZoom ?? model.lens.zoom) * pow(10, Double(offset) * zoomPerSlide))
            }.onEnded { _ in
                isPressed = false
                touches += 1
                if isSliding {
                    isSliding = false
                    startZoom = nil
                    model.zoomEnded()
                    withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.55)) { offset = 0 }
                } else if canCapture {
                    shoot()
                }
            })
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(isSaving ? "Saving photo" : "Take photo")
            .accessibilityValue(model.isAligned ? "Lined up" : "")
            .accessibilityAction { if canCapture { shoot() } }
            .accessibilityAdjustableAction { direction in
                guard model.lens.canZoom else { return }
                let step = direction == .increment ? 1.25 : 0.8
                model.zoomLive(to: model.lens.zoom * step)
                model.zoomEnded()
            }
            .accessibilityIdentifier("shutterButton")
    }

    private func setOpen(_ open: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { isOpen = open }
        touches += 1
    }

    // "1×", "2.4×", "0.5×": one decimal, none when it's whole.
    static func label(_ zoom: Double) -> String {
        let tenths = (zoom * 10).rounded() / 10
        return (tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)) + "×"
    }
}

// The zoom strip's dots: grey across the strip, blue from the middle to the shutter while it slides.
private struct ZoomDots: View {
    let isOpen: Bool
    let from: CGFloat
    let to: CGFloat

    var body: some View {
        GeometryReader { geometry in
            // The dots' coordinates start 64 points in from the strip's edge.
            let start = min(from, to) - 64, end = max(from, to) - 64
            Canvas { context, size in
                var grey = Path(), blue = Path()
                var x: CGFloat = 2.5
                while x < size.width {
                    for row in 0..<3 {
                        let dot = Path(ellipseIn: CGRect(x: x - 1.1, y: 2.5 + CGFloat(row) * 5 - 1.1, width: 2.2, height: 2.2))
                        if x >= start && x <= end { blue.addPath(dot) } else { grey.addPath(dot) }
                    }
                    x += 5
                }
                context.fill(grey, with: .color(.white.opacity(0.28)))
                context.fill(blue, with: .color(.zoomBlue))
            }
            .frame(width: geometry.size.width, height: 16)
        }
        .opacity(isOpen ? 1 : 0)
        .scaleEffect(x: isOpen ? 1 : 0.6, y: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Two small chevrons pointing apart: the shutter slides either way.
private struct SlideArrows: Shape {
    func path(in rect: CGRect) -> Path {
        let h = rect.height, w = rect.width
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + h / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + h / 2, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX + w - h / 2, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + w - h / 2, y: rect.maxY))
        return path
    }
}

// The compositions, in the room the smaller card leaves: a row that scrolls sideways, each a small
// frame with its lines and its plain name, and under the row one plain line on what the chosen one
// does. VoiceOver also says the rule's proper name. Choosing one keeps them open, so they can be
// tried in turn.
private struct CompositionPicker: View {
    let model: CameraModel

    var body: some View {
        VStack(spacing: 12) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Composition.allCases, id: \.self) { composition in
                            tile(composition).id(composition)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                // The row runs to the screen's edges, past the margin the card keeps.
                .padding(.horizontal, -10)
                // Opens on the chosen one, wherever it is in the row.
                .onAppear { scroller.scrollTo(model.composition, anchor: .center) }
            }
            ZStack {
                Text(model.composition.summary)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .id(model.composition)
                    .transition(.opacity)
            }
            .padding(.horizontal, 20)
            .animation(.easeOut(duration: 0.2), value: model.composition)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("compositionPicker")
    }

    private func tile(_ composition: Composition) -> some View {
        let isOn = composition == model.composition
        return Button { model.composition = composition } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.16))
                    CompositionShape(composition: composition)
                        .stroke(.white.opacity(isOn ? 0.95 : 0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                        .padding(2)
                }
                .frame(width: 50, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isOn ? Color.pixloBlue : .white.opacity(0.15), lineWidth: 2)
                }
                Text(composition.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOn ? .white : .white.opacity(0.55))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(width: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(composition.title)
        .accessibilityValue("\(composition.ruleName). \(composition.summary)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// What to point the phone at, in the middle of the card, while the chosen composition is about
// something the scene doesn't have. Reads the model itself so its frequent updates redraw only this.
private struct SceneTip: View {
    let model: CameraModel

    var body: some View {
        let tip = model.ready && !model.isInterrupted ? model.tip : nil
        ZStack {
            if let tip {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").font(.system(size: 17, weight: .semibold))
                    Text(tip).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(.horizontal, 30)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(tip)
            }
        }
        .animation(.easeOut(duration: 0.2), value: tip)
    }
}

// A composition's lines in a portrait frame, for its tile and its button. Auto shows thirds.
private struct CompositionShape: Shape {
    let composition: Composition

    func path(in rect: CGRect) -> Path {
        func grid(_ inset: CGFloat) -> Path {
            var path = Path()
            for fraction in [inset, 1 - inset] {
                path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
                path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
            }
            return path
        }
        // A point on a 30 by 51.9 portrait frame, the shape the drawings were made on.
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 30, y: rect.minY + rect.height * y / 51.9)
        }
        func lines(_ points: [[CGPoint]]) -> Path {
            var path = Path()
            for run in points { path.addLines(run) }
            return path
        }
        // A circle as wide as this share of the frame's width, round whatever the frame's shape.
        func circle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) -> Path {
            let r = rect.width * radius / 30, middle = at(x, y)
            return Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: r * 2, height: r * 2))
        }
        switch composition {
        case .auto, .thirds: return grid(1.0 / 3)
        case .golden: return grid(0.382)
        case .spiral: return GoldenSpiral(left: false, top: false).path(in: rect)
        case .triangles: return GoldenTriangles(falling: false).path(in: rect)
        case .center:
            var path = Path()
            let arm = min(rect.width, rect.height) * 0.14
            path.move(to: CGPoint(x: rect.midX - arm, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX + arm, y: rect.midY))
            path.move(to: CGPoint(x: rect.midX, y: rect.midY - arm))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + arm))
            return path
        case .close:
            // Corners at the frame's edges: the subject fills it.
            return lines([[at(3, 9), at(3, 3), at(9, 3)], [at(21, 3), at(27, 3), at(27, 9)],
                          [at(27, 42.9), at(27, 48.9), at(21, 48.9)], [at(9, 48.9), at(3, 48.9), at(3, 42.9)]])
        case .space:
            // A small subject on a third, with space all around.
            return Path(CGRect(origin: at(19, 31), size: CGSize(width: rect.width * 5 / 30, height: rect.height * 9 / 51.9)))
        case .facing:
            // The subject on a third, and the room in front of them.
            return lines([[at(20, 17.3), at(20, 34.6)], [at(15.5, 25.95), at(5, 25.95)],
                          [at(8.5, 22.45), at(5, 25.95), at(8.5, 29.45)]])
        case .lines:
            // Lines running together into the distance.
            return lines([[at(0, 51.9), at(15, 20), at(30, 51.9)], [at(9, 51.9), at(15, 20)], [at(21, 51.9), at(15, 20)]])
        case .frame:
            // An opening inside the frame.
            return Path(CGRect(origin: at(7, 12), size: CGSize(width: rect.width * 16 / 30, height: rect.height * 26 / 51.9)))
        case .mirror:
            // A line down the middle, and the same shape either side of it.
            return lines([[at(15, 0), at(15, 51.9)], [at(10, 18), at(5, 26), at(10, 34)], [at(20, 18), at(25, 26), at(20, 34)]])
        case .water:
            // A waterline with hills above it and their reflection below.
            return lines([[at(0, 26), at(30, 26)], [at(6, 26), at(11, 17), at(16, 26), at(20, 20), at(24, 26)],
                          [at(6, 26), at(11, 35), at(16, 26), at(20, 32), at(24, 26)]])
        case .sky:
            // A low horizon under a big sky, with the sun.
            var path = lines([[at(0, 34.6), at(30, 34.6)]])
            path.addPath(circle(22, 13, radius: 3))
            return path
        case .circle:
            // A round shape in the middle.
            return circle(15, 26, radius: 10)
        }
    }
}

// The composition button's icon: sparkles for Auto, else a small frame with the composition's lines.
private struct CompositionIcon: View {
    let composition: Composition

    var body: some View {
        if composition == .auto {
            Image(systemName: "sparkles").font(.system(size: 17, weight: .medium))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(.white, lineWidth: 1.6)
                CompositionShape(composition: composition).stroke(.white, lineWidth: 1.2)
            }
            .frame(width: 15, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous).inset(by: -1))
        }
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

// The one next move, at the bottom of the card: an arrow to point the phone toward the subject, arrows out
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
            .font(.system(size: 24, weight: .semibold))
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

    var body: some View {
        ZStack {
            switch model.lines?.onScreen(turns: model.turns) {
            case .grid(let inset): CompositionGrid(inset: inset)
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
    CameraScreen().environment(Subscriptions()).environment(FreePhotos()).environment(GalleryStore())
}
