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

// Finds the object the phone is pointed at in preview frames about ten times a second.
// The stream continuation, visible width, and frame timing are confined to queue.
final class SubjectTracker: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "camera.subject.tracking")
    private var continuation: AsyncStream<Sighting>.Continuation?
    private var visibleWidth: CGFloat = 1
    private var lastFrame = CMTime.zero

    // visibleWidth is the share of the frame's width the screen shows, centered.
    func subjects(visibleWidth: CGFloat) -> AsyncStream<Sighting> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async {
                self.visibleWidth = visibleWidth
                self.continuation = continuation
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let frame = sampleBuffer.imageBuffer, let continuation else { return }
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
}
