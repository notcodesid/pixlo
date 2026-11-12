import ARKit
import SwiftUI

// "Take my photo". The phone's owner frames the shot with the composition guide and sets it, walks
// into the picture, and hands the phone over. ARKit keeps track of where the phone is in the room the
// whole time, so the person now holding it can be told how to bring it back to where the shot was
// framed, in centimeters and directions. Once it's there the main camera takes the photo, at the same
// quality as any other, and takes it again if someone blinked.
//
// ARKit tracks through its own camera, and the main camera can't run beside it. So the shot is framed
// and found again through ARKit's, and for the photo ARKit pauses, the main camera comes on for the
// second or two the photo takes, and ARKit carries on from where it was.
//
@MainActor @Observable
final class HandoffModel: NSObject {
    enum Step { case framing, guiding, shooting }
    #if !targetEnvironment(simulator)
    let session = ARSession()
    #endif
    private(set) var step = Step.framing
    // Whether the phone knows where it is in the room, and what to do about it when it doesn't.
    private(set) var isTracking = false
    private(set) var trackingHelp: String? = "Move the phone around slowly so it finds its place in the room."
    private(set) var move: HandoffMove?
    // What the screen showed when the shot was framed, drawn faintly over the live view.
    private(set) var ghost: UIImage?
    // Whether the photo is being taken again because someone's eyes were closed in the last one.
    private(set) var isRetaking = false
    // The shutter only fires by itself once the phone has left the place the shot was framed from,
    // which is when the hand-off has happened, and after a photo, once it has left again.
    private(set) var isArmed = false
    // How many photos have been saved of the shot as it's set.
    private(set) var photosTaken = 0
    var message: String?
    var error: String?
    private let photos = PhotoService()
    @ObservationIgnored private var camera: CameraModel?
    private var current: simd_float4x4?
    private var reference: simd_float4x4?
    private var lastReadout = Date.distantPast
    private var lastStudy = 0.0
    private var matchedSince: Date?
    private var shot: Task<Void, Never>?
    private var simulation: Task<Void, Never>?

    // The main camera lets go of the lens before ARKit's takes it.
    func start(with camera: CameraModel) async {
        self.camera = camera
        await camera.rest()
        guard !Task.isCancelled else { return }
        #if targetEnvironment(simulator)
        simulate()
        #else
        guard ARWorldTrackingConfiguration.isSupported else {
            error = "This iPhone can't track its position."
            return
        }
        session.delegate = self
        session.run(Self.configuration, options: [.resetTracking, .removeExistingAnchors])
        #endif
    }

    func stop() {
        simulation?.cancel()
        shot?.cancel()
        #if !targetEnvironment(simulator)
        session.pause()
        #endif
    }

    // Remembers where the phone is now as the place the shot is taken from.
    func setFraming() {
        guard let current, isTracking else {
            error = "Move the phone around slowly until it finds its place in the room, then set the shot again."
            return
        }
        reference = current
        (isArmed, matchedSince, photosTaken) = (false, nil, 0)
        ghost = snapshot()
        step = .guiding
    }

    func reframe() {
        guard step == .guiding else { return }
        (reference, ghost, move) = (nil, nil, nil)
        step = .framing
    }

    // Each new position of the phone. The next move is worked out 15 times a second at most, so the
    // screen isn't redrawn on every camera frame.
    private func update(_ transform: simd_float4x4, help: String?) {
        let now = Date(), isTracking = help == nil
        current = transform
        if isTracking != self.isTracking { self.isTracking = isTracking }
        if help != trackingHelp { trackingHelp = help }
        guard step == .guiding, let reference, now.timeIntervalSince(lastReadout) >= 1.0 / 15 else { return }
        lastReadout = now
        let offset = HandoffOffset(from: transform, to: reference)
        let move = HandoffMove(offset, isMatched: self.move == .hold)
        if move != self.move { self.move = move }
        // Half a meter or half a radian away counts as having left.
        if !isArmed, offset.distance > 0.5 || offset.angle > 0.5 { isArmed = true }
        guard move == .hold, isTracking else {
            matchedSince = nil
            return
        }
        if matchedSince == nil { matchedSince = now }
        // Held in place for 0.4 seconds, so the photo isn't taken while the phone is still swinging in.
        if isArmed, now.timeIntervalSince(matchedSince ?? now) >= 0.4 { capture() }
    }

    // Takes the photo with the main camera: ARKit pauses and lets go of the lens, the photo is taken
    // and saved, and ARKit carries on.
    func capture() {
        guard step == .guiding, let camera else { return }
        step = .shooting
        (message, isRetaking, isArmed) = (nil, false, false)
        #if !targetEnvironment(simulator)
        session.pause()
        #endif
        shot = Task {
            do {
                let photo = try await camera.bestPhoto { self.isRetaking = true }
                try await photos.save(photo)
                photosTaken += 1
                message = "Saved to Photos"
            } catch {
                self.error = error.localizedDescription
            }
            // Closed meanwhile, the main camera is in use again and stays on.
            guard !Task.isCancelled else { return }
            await camera.rest()
            guard !Task.isCancelled else { return }
            matchedSince = nil
            step = .guiding
            #if !targetEnvironment(simulator)
            // Run again without starting over, ARKit finds its place in the room it already knows.
            session.run(Self.configuration)
            #endif
        }
    }

    #if targetEnvironment(simulator)
    private func snapshot() -> UIImage? { SimulatorCamera.photo }

    // The simulator can't track anything, so a hand-off is acted out: the phone starts where the shot
    // is framed, and once it's set, goes a meter away and comes back one correction at a time.
    private func simulate() {
        // A phone held upright looking along the room's -z: its +x points down and its +y along the room's +x.
        let upright = simd_float4x4(columns: (SIMD4<Float>(0, -1, 0, 0), SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 0, 1, 0), SIMD4<Float>(0, 0, 0, 1)))
        func placed(right: Float = 0, up: Float = 0, forward: Float = 0, turnedLeft: Float = 0, rolled: Float = 0) -> simd_float4x4 {
            var moved = matrix_identity_float4x4
            moved.columns.3 = SIMD4<Float>(right, up, -forward, 1)
            let turn = simd_float4x4(simd_quatf(angle: turnedLeft, axis: SIMD3<Float>(0, 1, 0)))
            let roll = simd_float4x4(simd_quatf(angle: rolled, axis: SIMD3<Float>(0, 0, 1)))
            return moved * turn * upright * roll
        }
        let path = [placed(right: 1.2, up: -0.1), placed(right: 0.35, up: -0.12), placed(forward: -0.4),
                    placed(turnedLeft: 0.17), placed(rolled: 0.1), placed()]
        simulation = Task { [weak self] in
            var steps = 0
            while !Task.isCancelled {
                guard let self else { return }
                // The sample photo is looked at over and over, as a camera's frames are on a phone.
                self.camera?.camera.look()
                if self.step == .framing {
                    steps = 0
                    self.update(upright, help: nil)
                } else {
                    self.update(path[min(steps / 35, path.count - 1)], help: nil)
                    steps += 1
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    #else
    // World tracking through the main back camera's whole 4:3 picture, the view the photo will have.
    private static let configuration: ARWorldTrackingConfiguration = {
        let configuration = ARWorldTrackingConfiguration()
        let format = ARWorldTrackingConfiguration.supportedVideoFormats.first {
            $0.captureDeviceType == .builtInWideAngleCamera && abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3) < 0.01
        }
        if let format { configuration.videoFormat = format }
        return configuration
    }()

    // While the shot is being framed, the composition guide follows ARKit's frames, ten a second.
    private func study(_ frame: CVPixelBuffer, at time: TimeInterval) {
        guard step == .framing, abs(time - lastStudy) >= 0.1 else { return }
        lastStudy = time
        camera?.study(sideways: frame)
    }

    // What the screen shows now, small: the camera's picture turned upright for a screen held upright.
    private func snapshot() -> UIImage? {
        guard let buffer = session.currentFrame?.capturedImage else { return nil }
        let upright = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let scale = 640 / max(upright.extent.width, upright.extent.height)
        let small = upright.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(small, from: small.extent).map { UIImage(cgImage: $0) }
    }
    #endif
}

#if !targetEnvironment(simulator)
// ARKit calls these on the main queue.
extension HandoffModel: ARSessionDelegate {
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let transform = frame.camera.transform, picture = frame.capturedImage, time = frame.timestamp
        let help = Self.help(for: frame.camera.trackingState)
        MainActor.assumeIsolated {
            update(transform, help: help)
            study(picture, at: time)
        }
    }

    // After the app has been in the background, find the same place again instead of starting over.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let reason = error.localizedDescription
        MainActor.assumeIsolated { self.error = reason }
    }

    // What to do while the phone doesn't know where it is in the room, or nil when it does.
    nonisolated static func help(for state: ARCamera.TrackingState) -> String? {
        switch state {
        case .normal: nil
        case .limited(.initializing): "Move the phone around slowly so it finds its place in the room."
        case .limited(.excessiveMotion): "Slow down. The phone is moving too fast to follow."
        case .limited(.insufficientFeatures): "Point the phone at something with more detail."
        default: "Point the phone at the scene and hold it steady."
        }
    }
}

// The live view from ARKit's own camera. It keeps its last picture while ARKit is paused for a photo.
private struct TrackedPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = false
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
#endif

struct HandoffScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    // The main camera's model, for its composition guide while the shot is framed, and for the photo.
    let camera: CameraModel
    @State private var model = HandoffModel()
    @State private var showsGhost = true

    var body: some View {
        ZStack {
            // Laid out like the main camera: the 3:4 picture under the top buttons, on black.
            VStack(spacing: 0) {
                viewfinder.padding(.top, 44)
                Spacer(minLength: 0)
            }
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                controls
            }
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task { await model.start(with: camera) }
        .onDisappear { model.stop() }
        // The main screen switches the level off in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.watchLevel() }
        }
        .task(id: model.message) {
            guard let message = model.message else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, model.message == message else { return }
            model.message = nil
        }
        .sensoryFeedback(.selection, trigger: camera.composition)
        .sensoryFeedback(.success, trigger: model.message != nil) { _, isShown in isShown }
        .sensoryFeedback(.impact, trigger: model.move == .hold) { _, isHeld in isHeld }
        .sensoryFeedback(.impact, trigger: camera.isAligned) { _, isAligned in isAligned && model.step == .framing }
        .alert("Pixlo", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var topBar: some View {
        ZStack {
            if model.step == .framing { LevelOverlay(model: camera) }
            HStack {
                // ARKit lets go of the lens before the main camera, which starts as this closes, takes it.
                Button {
                    model.stop()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("handoffCloseButton")
                Spacer()
                if model.step == .framing {
                    CompositionButton(model: camera)
                } else {
                    Button { showsGhost.toggle() } label: {
                        Image(systemName: "square.on.square.dashed")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(showsGhost ? Color.yellow : .white.opacity(0.8))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Framed shot overlay")
                    .accessibilityValue(showsGhost ? "On" : "Off")
                    Button("Reframe") { model.reframe() }
                        .font(.system(size: 14, weight: .semibold))
                        .frame(minHeight: 44)
                        .disabled(model.step == .shooting)
                        .accessibilityIdentifier("handoffReframeButton")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
    }

    private var viewfinder: some View {
        ZStack {
            Color(white: 0.07)
            #if targetEnvironment(simulator)
            SimulatorPreview()
            #else
            TrackedPreview(session: model.session)
            // The main camera takes the photo, and shows its own picture while it does.
            if model.step == .shooting { CameraPreview(session: camera.camera.session) }
            #endif
            if model.step == .framing {
                // The shot is framed with the same guide as any other photo.
                CompositionOverlay(model: camera, showsGrid: false)
                FramingOverlay(model: camera)
                StyleLabel(model: camera)
            } else {
                // The shot as it was framed, faint, so the person holding the phone sees what to match.
                if showsGhost, model.step == .guiding, let ghost = model.ghost {
                    GeometryReader { geometry in
                        Image(uiImage: ghost)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .opacity(0.3)
                    }
                    .accessibilityHidden(true)
                }
                VStack {
                    Text(instruction)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                        .padding(10)
                    Spacer(minLength: 0)
                }
            }
        }
        .aspectRatio(3.0 / 4, contentMode: .fit)
        .clipped()
        .allowsHitTesting(false)
    }

    // What the person holding the phone is told, once the shot is set. In place with the shutter not
    // waiting to fire, the phone either hasn't left its owner's hands yet or has just taken the photo.
    private var instruction: String {
        switch model.step {
        case .shooting: model.isRetaking ? "Someone blinked. Hold still for one more." : "Hold still"
        case _ where !model.isTracking: model.trackingHelp ?? "Point the phone at the scene and hold it steady."
        case _ where model.move == .hold && !model.isArmed:
            model.photosTaken > 0 ? "Got it. Tap the button for another." : "Walk into the picture and hand the phone over."
        default: model.move?.text ?? "Walk into the picture and hand the phone over."
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            // The composition guide's next move while framing, then the way back to the framed shot.
            if model.step == .framing {
                HintView(model: camera)
            } else {
                HandoffHint(move: model.isTracking || model.step == .shooting ? model.move : nil)
            }
            Button {
                if model.step == .framing { model.setFraming() } else { model.capture() }
            } label: {
                ZStack {
                    DoodleCircle(seed: 1, inset: 3)
                        .stroke(isLinedUp ? Color.green : .white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    if model.step == .shooting {
                        ProgressView().tint(.white)
                    } else if model.step == .framing {
                        Text("Set").font(.system(size: 20, weight: .semibold))
                    } else {
                        DoodleCircle(seed: 2, isClosed: true).fill(.white).padding(8)
                    }
                }
                .frame(width: 80, height: 80)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.step == .shooting)
            .accessibilityLabel(model.step == .framing ? "Set the shot" : "Take photo")
            .accessibilityIdentifier("handoffShutterButton")
            Text(model.message ?? readout)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(minHeight: 32)
                .padding(.horizontal, 12)
        }
        .padding(.bottom, 8)
    }

    // Green on the button: the composition lined up while framing, then the phone back in its place.
    private var isLinedUp: Bool {
        model.step == .framing ? camera.isAligned : model.move == .hold
    }

    // Under the button: what to do while framing, and that the photo is being taken. While the phone is
    // guided back, the picture says everything.
    private var readout: String {
        switch model.step {
        case .framing: model.trackingHelp ?? "Frame the shot, then tap Set"
        case .shooting: "Taking the photo"
        case .guiding: ""
        }
    }
}

// The one next move for the person holding the phone, as a picture: an arrow the way to move or turn
// it, arrows out or in to step forward or back, a turn to straighten, then a check.
private struct HandoffHint: View {
    let move: HandoffMove?

    var body: some View {
        ZStack {
            switch move {
            // Screen angles run clockwise from right, and up on screen is negative.
            case .shift(let right, let up), .aim(let right, let up):
                symbol("arrow.right").rotationEffect(.radians(Double(atan2(-up, right))))
            case .step(let forward): symbol(forward > 0 ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
            case .straighten(let clockwise): symbol(clockwise ? "rotate.right" : "rotate.left")
            case .hold: symbol("checkmark").foregroundStyle(.green)
            case nil: EmptyView()
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .semibold))
            .shadow(color: .black.opacity(0.5), radius: 3)
    }
}
