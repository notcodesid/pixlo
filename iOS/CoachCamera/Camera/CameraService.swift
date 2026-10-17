@preconcurrency import AVFoundation
import Foundation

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
    private var configured = false
    private var pending: CheckedContinuation<Data, Error>?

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
        // Upright preview frames for the framing guide. Photos still work if this output can't be added.
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(tracker, queue: tracker.queue)
        if session.canAddOutput(frames) { session.addOutput(frames) }
        session.commitConfiguration()
        try use(.back)
        configured = true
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
        if let connection = frames.connection(with: .video) { orient(connection) }
        session.commitConfiguration()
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

    func subjects(visibleWidth: CGFloat) -> AsyncStream<Sighting> { tracker.subjects(visibleWidth: visibleWidth) }
    func follow(_ box: CGRect?) { tracker.follow(box) }
    func snapshot() async -> Data? { await tracker.snapshot() }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning else { continuation.resume(throwing: CameraError.unavailable); return }
                guard self.pending == nil else { continuation.resume(throwing: CameraError.busy); return }
                self.pending = continuation
                if let connection = self.output.connection(with: .video) { self.orient(connection) }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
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
