import CoreImage
import ImageIO
import Vision

// Tells closed eyes from open ones, so a photo taken with nobody watching the screen isn't the one
// where someone blinked. How open an eye is, is the area inside its outline over the square of the
// outline's length, which doesn't change with the eye's size or tilt: about 0.2 open, under 0.1
// closed. A person's reading is their more open eye's: a face turned aside hides one eye, and a blink
// closes both.
enum EyeCheck {
    // Eyes less open than this count as closed, and faces shorter than this many pixels are too small
    // to tell. Both were set against portraits with open and with closed eyes.
    static let closed: CGFloat = 0.12
    static let smallestFace: CGFloat = 50

    // What a finished photo shows of the people it's of: how many have their eyes closed, and how open
    // the least open eyes are.
    struct Reading: Equatable {
        var blinking = 0
        var openness: CGFloat = 1

        // Fewer people blinking is better, then eyes more open.
        func isBetter(than other: Reading) -> Bool {
            blinking != other.blinking ? blinking < other.blinking : openness > other.openness
        }
    }

    // How open a face's eyes are, or nil when the face is too small to tell. size is the picture's, in pixels.
    static func openness(of face: VNFaceObservation, in size: CGSize) -> CGFloat? {
        guard face.boundingBox.height * size.height >= smallestFace, let landmarks = face.landmarks else { return nil }
        return [landmarks.leftEye, landmarks.rightEye].compactMap { eye in
            eye.flatMap { openness(of: $0.pointsInImage(imageSize: size)) }
        }.max()
    }

    private static func openness(of outline: [CGPoint]) -> CGFloat? {
        guard outline.count >= 4 else { return nil }
        var area: CGFloat = 0, length: CGFloat = 0
        for (index, point) in outline.enumerated() {
            let next = outline[(index + 1) % outline.count]
            area += point.x * next.y - next.x * point.y
            for other in outline { length = max(length, hypot(point.x - other.x, point.y - other.y)) }
        }
        return length > 0 ? abs(area) / 2 / (length * length) : nil
    }

    // Reads a photo file at a size where faces are still large, turned the way it's shown. Nil when
    // there's nobody in it whose eyes can be read.
    static func read(_ photo: Data) -> Reading? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2400]
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return read(image)
    }

    // The photo is of the nearest person and anyone about as near, as the framing guide has it. Someone
    // counts as blinking only when two readings agree: the outline of their eyes, and Core Image's own
    // blink detector. Either one alone calls some open eyes closed, narrowed ones above all; a missed
    // blink costs a photo any camera would have taken, and a false one costs retakes every time.
    static func read(_ image: CGImage) -> Reading? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let faces = (request.results ?? []).sorted { $0.boundingBox.height > $1.boundingBox.height }
        guard let nearest = faces.first else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        var reading: Reading?
        var blinks: [CIFaceFeature]?
        for face in faces where face.boundingBox.height >= nearest.boundingBox.height * 0.6 {
            guard let openness = openness(of: face, in: size) else { continue }
            var next = reading ?? Reading()
            next.openness = min(next.openness, openness)
            if openness < closed {
                // The second opinion is only asked for once someone looks to be blinking.
                if blinks == nil {
                    blinks = detector?.features(in: CIImage(cgImage: image), options: [CIDetectorEyeBlink: true]).compactMap { $0 as? CIFaceFeature } ?? []
                }
                // Both work in pixels from the bottom-left corner.
                let box = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
                let distance: (CIFaceFeature) -> CGFloat = { hypot($0.bounds.midX - box.midX, $0.bounds.midY - box.midY) }
                if let same = blinks?.min(by: { distance($0) < distance($1) }), distance(same) < box.width / 2,
                   same.leftEyeClosed, same.rightEyeClosed {
                    next.blinking += 1
                }
            }
            reading = next
        }
        return reading
    }

    private static let detector = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
}
