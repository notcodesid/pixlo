#if targetEnvironment(simulator)
import SwiftUI

// The simulator has no camera, so simulator builds frame and capture a drawn 3:4 sample photo
// instead. Starting needs no camera permission; capture returns the photo as JPEG data.
@MainActor
final class SimulatorCamera {
    private var continuation: AsyncStream<Sighting>.Continuation?
    private var visibleWidth: CGFloat = 1

    func start() async throws {}
    func stop() {}
    // The sample photo has no lenses to zoom between and no front camera, so those buttons stay hidden.
    func lens() async -> CameraLens { CameraLens() }
    func zoom(to level: Double) async -> CameraLens { CameraLens() }
    func flip() async throws -> CameraLens { CameraLens() }

    func capture() async throws -> Data {
        guard let jpeg = Self.jpeg else { throw CameraService.CameraError.captureFailed }
        return jpeg
    }

    // The simulator can't run Vision's saliency model, so this reports the drawn figure's bounds
    // the way SubjectTracker reports a detected subject: normalized to the visible middle of the frame.
    func subjects(visibleWidth: CGFloat) -> AsyncStream<Sighting> {
        self.visibleWidth = visibleWidth
        let (stream, continuation) = AsyncStream.makeStream(of: Sighting.self)
        self.continuation = continuation
        continuation.yield(.salient(figure))
        return stream
    }

    // The sample photo never moves, so following a subject just reports it where the model saw it.
    func follow(_ box: CGRect?) {
        continuation?.yield(box.map(Sighting.followed) ?? .salient(figure))
    }

    // What the screen shows of the sample photo, with the long edge at 512 pixels, like a camera snapshot.
    func snapshot() async -> Data? {
        guard let image = Self.photo.cgImage else { return nil }
        let width = CGFloat(image.width) * visibleWidth
        guard let visible = image.cropping(to: CGRect(x: (CGFloat(image.width) - width) / 2, y: 0, width: width, height: CGFloat(image.height))) else { return nil }
        let scale = min(1, 512 / CGFloat(max(visible.width, visible.height)))
        let size = CGSize(width: CGFloat(visible.width) * scale, height: CGFloat(visible.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.7) { _ in
            UIImage(cgImage: visible).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private var figure: CGRect {
        let figure = CGRect(x: 464.0 / 1200, y: 690.0 / 1600, width: 192.0 / 1200, height: 730.0 / 1600)
        let hidden = (1 - visibleWidth) / 2
        return CGRect(x: (figure.minX - hidden) / visibleWidth, y: figure.minY, width: figure.width / visibleWidth, height: figure.height)
    }

    static let photo: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600), format: format).image { context in
            func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
            let sky = [rgb(0.45, 0.63, 0.85), rgb(0.98, 0.82, 0.64)].map(\.cgColor) as CFArray
            if let gradient = CGGradient(colorsSpace: nil, colors: sky, locations: nil) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 1060), options: [])
            }
            // A setting sun behind hills, a tree cut off by the edge, and a lamp post behind a backlit subject.
            let post = rgb(0.27, 0.28, 0.31), figure = rgb(0.14, 0.15, 0.20)
            let shapes: [(UIColor, UIBezierPath)] = [
                (rgb(1, 0.94, 0.78), .init(ovalIn: CGRect(x: 785, y: 795, width: 170, height: 170))),
                (rgb(0.55, 0.58, 0.70), .init(ovalIn: CGRect(x: -400, y: 880, width: 2000, height: 600))),
                (rgb(0.33, 0.46, 0.29), .init(rect: CGRect(x: 0, y: 1060, width: 1200, height: 540))),
                (rgb(0.32, 0.24, 0.18), .init(rect: CGRect(x: 36, y: 700, width: 64, height: 440))),
                (rgb(0.22, 0.36, 0.25), .init(ovalIn: CGRect(x: -200, y: 380, width: 480, height: 440))),
                (post, .init(rect: CGRect(x: 602, y: 500, width: 16, height: 600))),
                (post, .init(roundedRect: CGRect(x: 580, y: 476, width: 60, height: 36), cornerRadius: 12)),
                (figure, .init(roundedRect: CGRect(x: 486, y: 1080, width: 62, height: 340), cornerRadius: 28)),
                (figure, .init(roundedRect: CGRect(x: 572, y: 1080, width: 62, height: 340), cornerRadius: 28)),
                (figure, .init(roundedRect: CGRect(x: 464, y: 818, width: 192, height: 300), cornerRadius: 72)),
                (figure, .init(ovalIn: CGRect(x: 502, y: 690, width: 116, height: 116)))
            ]
            for (color, path) in shapes { color.setFill(); path.fill() }
        }
    }()
    private static let jpeg = photo.jpegData(compressionQuality: 0.9)
}

struct SimulatorPreview: View {
    var body: some View {
        GeometryReader { geometry in
            Image(uiImage: SimulatorCamera.photo)
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
        }
        .accessibilityHidden(true)
    }
}
#endif
