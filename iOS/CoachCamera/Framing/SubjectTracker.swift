@preconcurrency import AVFoundation
import CoreImage
import Vision

// What the camera reports about the subject. Boxes are normalized to the visible part of the
// frame with a top-left origin.
enum Sighting: Sendable {
    case salient(CGRect?) // On-device guess: the standout object nearest the middle, if any.
    case followed(CGRect) // The vision model's subject, tracked live.
    case lost // Tracking the model's subject failed.
}

// Finds the object the phone is pointed at in preview frames about ten times a second, or follows a given
// subject on every frame. The stream continuation, visible width, tracking state, pending snapshot,
// and frame timing are confined to queue.
final class SubjectTracker: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "camera.subject.tracking")
    private var continuation: AsyncStream<Sighting>.Continuation?
    private var visibleWidth: CGFloat = 1
    private var lastFrame = CMTime.zero
    private var tracking: VNTrackObjectRequest?
    private var misses = 0
    private var sequence = VNSequenceRequestHandler()
    private var pendingSnapshot: CheckedContinuation<Data?, Never>?
    private let context = CIContext()

    // visibleWidth is the share of the frame's width the screen shows, centered.
    func subjects(visibleWidth: CGFloat) -> AsyncStream<Sighting> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async {
                self.visibleWidth = visibleWidth
                self.continuation = continuation
            }
        }
    }

    // Starts following a subject from the next frame, or goes back to saliency when box is nil.
    func follow(_ box: CGRect?) {
        queue.async {
            self.sequence = VNSequenceRequestHandler()
            self.misses = 0
            self.tracking = box.map { box in
                let request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: self.frameBox(box)))
                request.trackingLevel = .accurate
                return request
            }
        }
    }

    // The next frame's visible part as a small JPEG for the vision model.
    func snapshot() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.pendingSnapshot?.resume(returning: nil)
                self.pendingSnapshot = continuation
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let frame = sampleBuffer.imageBuffer else { return }
        if let pending = pendingSnapshot {
            pendingSnapshot = nil
            pending.resume(returning: jpeg(frame))
        }
        guard let continuation else { return }
        if let tracking {
            let tracked = (try? sequence.perform([tracking], on: frame, orientation: .up)) != nil
                ? tracking.results?.first as? VNDetectedObjectObservation : nil
            if let tracked, tracked.confidence >= 0.3 {
                tracking.inputObservation = tracked
                misses = 0
                continuation.yield(.followed(visibleBox(tracked.boundingBox)))
            } else if misses < 15 {
                // Rides out brief drops, like motion blur, for about half a second before giving up.
                misses += 1
            } else {
                self.tracking = nil
                continuation.yield(.lost)
            }
            return
        }
        let time = sampleBuffer.presentationTimeStamp
        guard (time - lastFrame).seconds >= 0.1 else { return }
        lastFrame = time
        continuation.yield(.salient(Self.subject(in: VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up), visibleWidth: visibleWidth)))
    }

    // The salient object nearest the middle of the screen, which is usually what the phone is pointed at,
    // normalized to the visible part with a top-left origin, or nil if nothing stands out. Vision reports
    // results relative to the region of interest.
    private static func subject(in handler: VNImageRequestHandler, visibleWidth: CGFloat) -> CGRect? {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        request.regionOfInterest = CGRect(x: (1 - visibleWidth) / 2, y: 0, width: visibleWidth, height: 1)
        try? handler.perform([request])
        guard let box = request.results?.first?.salientObjects?
            .map(\.boundingBox).min(by: { rank($0) < rank($1) }) else { return nil }
        return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    // The box's distance from the middle, zero when it covers the middle, then the larger box first.
    private static func rank(_ box: CGRect) -> (CGFloat, CGFloat) {
        let dx = max(box.minX - 0.5, 0.5 - box.maxX, 0)
        let dy = max(box.minY - 0.5, 0.5 - box.maxY, 0)
        return (hypot(dx, dy), -box.width * box.height)
    }

    // Visible part, top-left origin -> whole frame, bottom-left origin (Vision's convention), and back.
    private func frameBox(_ box: CGRect) -> CGRect {
        CGRect(x: (1 - visibleWidth) / 2 + box.minX * visibleWidth, y: 1 - box.maxY, width: box.width * visibleWidth, height: box.height)
    }

    private func visibleBox(_ box: CGRect) -> CGRect {
        CGRect(x: (box.minX - (1 - visibleWidth) / 2) / visibleWidth, y: 1 - box.maxY, width: box.width / visibleWidth, height: box.height)
    }

    // Crops to what the screen shows and scales the long edge to 512 pixels: enough for the model to see the layout, and quick to upload.
    private func jpeg(_ frame: CVPixelBuffer) -> Data? {
        let image = CIImage(cvPixelBuffer: frame)
        let extent = image.extent
        let visible = CGRect(x: extent.minX + extent.width * (1 - visibleWidth) / 2, y: extent.minY,
                             width: extent.width * visibleWidth, height: extent.height)
        let scale = min(1, 512 / max(visible.width, visible.height))
        let output = image.cropped(to: visible).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return context.jpegRepresentation(of: output, colorSpace: space,
                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
    }
}
