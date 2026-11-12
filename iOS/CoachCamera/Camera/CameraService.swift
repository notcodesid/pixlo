@preconcurrency import AVFoundation
import Foundation
import os

// What the current camera offers: its zoom levels as the system camera labels them (0.5 is the ultra
// wide), the one in use, and whether there's another camera to flip to.
struct CameraLens: Equatable, Sendable {
    var isFront = false
    var zooms: [Double] = []
    var zoom = 1.0
    var canFlip = false
}

// All capture-session mutations and delegate state are confined to queue.
final class CameraService: NSObject, @unchecked Sendable, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.capture.session")
    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let tracker = SubjectTracker()
    private var input: AVCaptureDeviceInput?
    // Tells which way up the phone is held, so a photo taken sideways comes out the right way up.
    private var rotation: AVCaptureDevice.RotationCoordinator?
    // Device zoom factor per displayed 1×, and the displayed level in use.
    private var zoomScale = 1.0
    private var zoomLevel = 1.0
    private var configured = false
    // Whether the camera is meant to be on, so it can be put back on after the system stops it.
    private var wantsRunning = false
    private var interruption: AsyncStream<Bool>.Continuation?
    private var pending: CheckedContinuation<Data, Error>?
    // Whether a frame from another camera is still being studied, so they're never queued up.
    private let isStudying = OSAllocatedUnfairLock(initialState: false)

    enum CameraError: LocalizedError {
        case permission, unavailable, captureFailed, busy
        var errorDescription: String? {
            switch self {
            case .permission: return "Allow camera access in Settings to take photos."
            case .unavailable: return "No camera is available. Use a real iPhone to try the camera."
            case .captureFailed: return "The photo could not be captured. Try again."
            case .busy: return "The camera is busy. Try again in a moment."
            }
        }
    }

    func start() async throws {
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard allowed else { throw CameraError.permission }
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    if !self.configured { try self.configure() }
                    self.wantsRunning = true
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func configure() throws {
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddOutput(output) else { session.commitConfiguration(); throw CameraError.unavailable }
        session.addOutput(output)
        // Lets each photo ask for the system camera's full processing (Deep Fusion, Smart HDR, Night mode).
        output.maxPhotoQualityPrioritization = .quality
        // Upright preview frames for the framing guide. Photos still work if this output can't be added.
        frames.alwaysDiscardsLateVideoFrames = true
        // Brightness and color in separate planes, which is how the scene is read.
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        if frames.availableVideoPixelFormatTypes.contains(format) {
            frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        }
        frames.setSampleBufferDelegate(tracker, queue: tracker.queue)
        if session.canAddOutput(frames) { session.addOutput(frames) }
        session.commitConfiguration()
        try use(.back)
        configured = true
        // After a tap to focus, a changed scene hands focus back to the camera, centered.
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.setFocus(CGPoint(x: 0.5, y: 0.5), locked: false) }
        }
        // Something else can take the camera for a while, like a call. The session carries on by itself
        // afterwards; the screen is told meanwhile.
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { self?.interruption?.yield(true) }
        }
        center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { self?.interruption?.yield(false) }
        }
        // The system restarting its media services stops the session for good, so it's started again.
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] notice in
            guard (notice.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.code == .mediaServicesWereReset else { return }
            self?.queue.async {
                guard let self, self.wantsRunning, !self.session.isRunning else { return }
                self.session.startRunning()
            }
        }
    }

    // The back camera is the virtual device spanning its lenses when there is one, so zooming switches
    // lenses like the system camera does.
    private static func device(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInWideAngleCamera]
        return types.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: position) }.first
    }

    // Swaps the session's camera and starts it at 1×. Connections to the new input start fresh, so the
    // frames are oriented again; the zoom is set once the session has applied the new camera's format.
    private func use(_ position: AVCaptureDevice.Position) throws {
        guard let device = Self.device(at: position) else { throw CameraError.unavailable }
        let next = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        if let input { session.removeInput(input) }
        guard session.canAddInput(next) else {
            if let input { session.addInput(input) }
            session.commitConfiguration()
            throw CameraError.unavailable
        }
        session.addInput(next)
        input = next
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        if let connection = frames.connection(with: .video) { orient(connection) }
        session.commitConfiguration()
        useFullResolution(of: device)
        // Zoom factor 1 is the widest lens. When that's the ultra wide, the system camera calls the next lens 1×.
        zoomScale = device.constituentDevices.first?.deviceType == .builtInUltraWideCamera
            ? device.virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1 : 1
        setZoom(1, animated: false)
    }

    // Lets photos be as large as this camera offers: 48 megapixels on phones with a 48 MP sensor, like
    // the system camera's highest resolution setting. Each photo then asks for the size the light
    // allows. The camera's format is settled once the session has committed the new input, so this
    // runs after that.
    private func useFullResolution(of device: AVCaptureDevice) {
        func pixels(_ size: CMVideoDimensions) -> Int { Int(size.width) * Int(size.height) }
        guard let size = device.activeFormat.supportedMaxPhotoDimensions.max(by: { pixels($0) < pixels($1) }) else { return }
        output.maxPhotoDimensions = size
    }

    // The size to ask for, by how much light there is. A 48 MP sensor reaches that size by reading
    // every pixel on its own, and in dim light each one catches too little: the photo comes out darker
    // and noisier than one where pixels are combined in fours, and the phone's low-light processing
    // works on the combined ones. The phone doesn't step down by itself when 48 MP is asked for, so
    // this does what the system camera does: full size in good light, up to 24 MP indoors, and 12 MP
    // when it's dim. The light is read from the exposure the camera has settled on, as a light value at
    // ISO 100: about 13 in daylight, 7 in a lit room, 4 in a dim one. The two thresholds are estimates.
    private func photoSize() -> CMVideoDimensions {
        let largest = output.maxPhotoDimensions
        guard let device = input?.device else { return largest }
        let seconds = device.exposureDuration.seconds, iso = Double(device.iso), aperture = Double(device.lensAperture)
        guard seconds > 0, iso > 0, aperture > 0 else { return largest }
        let light = log2(aperture * aperture / seconds) - log2(iso / 100)
        guard light < 8 else { return largest }
        func pixels(_ size: CMVideoDimensions) -> Int { Int(size.width) * Int(size.height) }
        let sizes = device.activeFormat.supportedMaxPhotoDimensions.filter { pixels($0) <= pixels(largest) }.sorted { pixels($0) < pixels($1) }
        let limit = light >= 5 ? 25_000_000 : 13_000_000
        return sizes.last { pixels($0) <= limit } ?? sizes.first ?? largest
    }

    // Focuses and exposes on a tapped point, given as a share of the upright frame from its top-left
    // corner. Like the system camera, the camera goes back to focusing on its own once the scene changes.
    func focus(at point: CGPoint) {
        queue.async { self.setFocus(self.devicePoint(point), locked: true) }
    }

    private func setFocus(_ point: CGPoint, locked: Bool) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let focus: AVCaptureDevice.FocusMode = locked ? .autoFocus : .continuousAutoFocus
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(focus) {
            device.focusPointOfInterest = point
            device.focusMode = focus
        }
        if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposurePointOfInterest = point
            device.exposureMode = .continuousAutoExposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = locked
    }

    // The camera's own coordinates are the sensor's, which lies sideways in a portrait phone. The frame
    // output is upright and mirrored like the preview, so it knows the way back; without it, this is
    // the back camera's portrait mapping.
    private func devicePoint(_ point: CGPoint) -> CGPoint {
        guard frames.connection(with: .video) != nil else { return CGPoint(x: point.y, y: 1 - point.x) }
        let spot = frames.metadataOutputRectConverted(fromOutputRect: CGRect(x: point.x - 0.005, y: point.y - 0.005, width: 0.01, height: 0.01))
        return CGPoint(x: min(max(spot.midX, 0), 1), y: min(max(spot.midY, 0), 1))
    }

    // Upright, and mirrored for the front camera so frames and photos match its mirrored preview,
    // like the system camera's default.
    private func orient(_ connection: AVCaptureConnection) {
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = input?.device.position == .front
        }
    }

    private func setZoom(_ level: Double, animated: Bool) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let factor = min(max(level * zoomScale, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        if animated { device.ramp(toVideoZoomFactor: factor, withRate: 8) } else { device.videoZoomFactor = factor }
        zoomLevel = level
    }

    // The back camera offers the system camera's levels its lenses and digital zoom can reach.
    private var lensInfo: CameraLens {
        guard let device = input?.device else { return CameraLens() }
        let range = device.minAvailableVideoZoomFactor...device.maxAvailableVideoZoomFactor
        let zooms = device.position == .back ? [0.5, 1, 2, 5].filter { range.contains($0 * zoomScale) } : []
        let other: AVCaptureDevice.Position = device.position == .back ? .front : .back
        return CameraLens(isFront: device.position == .front, zooms: zooms, zoom: zoomLevel,
                          canFlip: Self.device(at: other) != nil)
    }

    func lens() async -> CameraLens {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.lensInfo) }
        }
    }

    func zoom(to level: Double) async -> CameraLens {
        await withCheckedContinuation { continuation in
            queue.async {
                self.setZoom(level, animated: true)
                continuation.resume(returning: self.lensInfo)
            }
        }
    }

    // Switches between the back and front cameras.
    func flip() async throws -> CameraLens {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    try self.use(self.input?.device.position == .front ? .back : .front)
                    continuation.resume(returning: self.lensInfo)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func subjects() -> AsyncStream<Sighting> { tracker.subjects() }
    func level(_ tilt: Double?) { tracker.level(tilt) }

    // Reports true when something else takes the camera, and false when it's back.
    func interruptions() -> AsyncStream<Bool> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async { self.interruption = continuation }
        }
    }

    func stop() {
        queue.async {
            self.wantsRunning = false
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // "Take my photo" frames the shot through ARKit's camera, which can't run beside this one, and
    // comes back to this one for the photo itself. Resting stops the camera and returns once it's let
    // go, so ARKit's can start.
    func rest() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.wantsRunning = false
                if self.session.isRunning { self.session.stopRunning() }
                continuation.resume()
            }
        }
    }

    // Meanwhile the framing guide follows ARKit's frames, which come as the sensor holds them, on their
    // side. A frame that arrives while the last one is still being studied is dropped.
    func study(sideways frame: CVPixelBuffer) {
        let isFree = isStudying.withLock { isBusy in
            defer { isBusy = true }
            return !isBusy
        }
        guard isFree else { return }
        // From here on the frame is only read, and only on the tracker's queue.
        nonisolated(unsafe) let frame = frame
        tracker.queue.async {
            self.tracker.read(sideways: frame)
            self.isStudying.withLock { $0 = false }
        }
    }

    // Starts the back camera at 1×, whatever was in use before: the view ARKit's camera showed.
    func startWide() async throws -> CameraLens {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if !self.configured { try self.configure() }
                    if self.input?.device.position != .back { try self.use(.back) } else { self.setZoom(1, animated: false) }
                    self.wantsRunning = true
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume(returning: self.lensInfo)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    // Returns once the camera, just started, has found its focus, exposure and color, which takes it a
    // few frames: after 0.3 seconds at the earliest and a second at the latest.
    func settle() async {
        for check in 1...20 {
            try? await Task.sleep(for: .milliseconds(50))
            let isSettled = await withCheckedContinuation { continuation in
                queue.async {
                    let device = self.input?.device
                    continuation.resume(returning: device.map { !$0.isAdjustingFocus && !$0.isAdjustingExposure && !$0.isAdjustingWhiteBalance } ?? true)
                }
            }
            if isSettled, check >= 6 { return }
        }
    }

    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning else { continuation.resume(throwing: CameraError.unavailable); return }
                guard self.pending == nil else { continuation.resume(throwing: CameraError.busy); return }
                self.pending = continuation
                if let connection = self.output.connection(with: .video) {
                    self.orient(connection)
                    // The screen stays upright, but the photo follows how the phone is held, like the system camera's.
                    if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture, connection.isVideoRotationAngleSupported(angle) {
                        connection.videoRotationAngle = angle
                    }
                }
                // Like the system camera's defaults: HEIF where the phone can encode it, as large as the
                // light allows, with quality put ahead of speed. The photo is saved as delivered, HDR gain
                // map and metadata included.
                let settings = self.output.availablePhotoCodecTypes.contains(.hevc)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
                settings.maxPhotoDimensions = self.photoSize()
                settings.photoQualityPrioritization = self.output.maxPhotoQualityPrioritization
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        queue.async {
            guard let pending = self.pending else { return }
            self.pending = nil
            if let error { pending.resume(throwing: error) }
            else if let data { pending.resume(returning: data) }
            else { pending.resume(throwing: CameraError.captureFailed) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard let error else { return }
        queue.async {
            self.pending?.resume(throwing: error)
            self.pending = nil
        }
    }
}
