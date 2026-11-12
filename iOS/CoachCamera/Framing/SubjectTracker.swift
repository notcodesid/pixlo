@preconcurrency import AVFoundation
import Accelerate
import Vision

// Studies preview frames about ten times a second. It finds what the phone is pointed at: a person or
// a group when there are faces, otherwise the object that stands out. It also reads the scene: the
// horizon, where leading lines meet, whether the frame mirrors left to right or top to bottom, and
// any ring or opening that frames the view. Everything is
// reported in the frame as the photo will be seen, upright however the phone is held. The stream
// continuation, frame timing, tilt, hold, and everything remembered between frames are confined to queue.
final class SubjectTracker: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "camera.subject.tracking")
    private var continuation: AsyncStream<Sighting>.Continuation?
    private var lastFrame = CMTime.zero
    private var tilt: Double?
    private var turns = 0
    private var facing: Subject.Facing?
    private var isSymmetrical = false
    private var horizon = Steady<CGFloat>(), meetingPoint = Steady<CGPoint>(), axis = Steady<CGFloat>()
    private var mirrorLine = Steady<CGFloat>(), ring = Steady<SceneLayout.Ring>(), opening = Steady<CGRect>()

    // Reports each look at the frame.
    func subjects() -> AsyncStream<Sighting> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async { self.continuation = continuation }
        }
    }

    // How far the phone is rolled from upright, clockwise in radians, or nil while it's held flat.
    func level(_ tilt: Double?) {
        queue.async { self.tilt = tilt }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let frame = sampleBuffer.imageBuffer else { return }
        let time = sampleBuffer.presentationTimeStamp
        guard (time - lastFrame).seconds >= 0.1 else { return }
        lastFrame = time
        read(frame)
    }

    // Studies a frame from another camera and reports it like one of this camera's own. ARKit's camera,
    // which "Take my photo" frames through, hands frames over as the sensor holds them: on their side,
    // with the picture's top along the left edge. Called on queue.
    func read(sideways frame: CVPixelBuffer) {
        if let upright = Self.turnedUpright(frame) { read(upright) }
    }

    // A quarter turn clockwise, plane by plane, so the brightness and color come through untouched.
    static func turnedUpright(_ frame: CVPixelBuffer) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(frame)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return nil }
        var turned: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, CVPixelBufferGetHeight(frame), CVPixelBufferGetWidth(frame), format, attributes, &turned)
        guard let turned, CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard CVPixelBufferLockBaseAddress(turned, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(turned, []) }
        func plane(_ index: Int, of buffer: CVPixelBuffer) -> vImage_Buffer {
            vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(buffer, index), height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(buffer, index)),
                          width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(buffer, index)), rowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, index))
        }
        // Brightness is one byte a pixel. Color is a pair of bytes a pixel, turned as one 16-bit value.
        var (brightness, turnedBrightness, color, turnedColor) = (plane(0, of: frame), plane(0, of: turned), plane(1, of: frame), plane(1, of: turned))
        let clockwise = UInt8(kRotate90DegreesClockwise)
        guard vImageRotate90_Planar8(&brightness, &turnedBrightness, clockwise, 0, 0) == kvImageNoError,
              vImageRotate90_Planar16U(&color, &turnedColor, clockwise, 0, 0) == kvImageNoError else { return nil }
        return turned
    }

    // Looks at one upright frame and reports what it shows. Called on queue.
    func read(_ frame: CVPixelBuffer) {
        guard let continuation else { return }
        let hold = turns
        var sighting = look(at: frame, tilt: tilt)
        // A new hold is a new frame, so what was read in the old one doesn't carry over.
        if turns != hold {
            (horizon, meetingPoint, axis) = (Steady(), Steady(), Steady())
            (mirrorLine, ring, opening) = (Steady(), Steady(), Steady())
        }
        // A scene reading has to hold still over a few frames before it moves the guide.
        sighting.scene.horizon = horizon.update(sighting.scene.horizon, within: 0.06) { abs($0 - $1) }
        sighting.scene.axis = axis.update(sighting.scene.axis, within: 0.06) { abs($0 - $1) }
        sighting.scene.meetingPoint = meetingPoint.update(sighting.scene.meetingPoint, within: 0.1) { hypot($0.x - $1.x, $0.y - $1.y) }
        sighting.scene.mirrorLine = mirrorLine.update(sighting.scene.mirrorLine, within: 0.06) { abs($0 - $1) }
        sighting.scene.ring = ring.update(sighting.scene.ring, within: 0.1) { hypot($0.center.x - $1.center.x, $0.center.y - $1.center.y) }
        sighting.scene.opening = opening.update(sighting.scene.opening, within: 0.1) { hypot($0.midX - $1.midX, $0.midY - $1.midY) }
        continuation.yield(sighting)
    }

    // What one frame shows on its own, before the scene readings are steadied. The frame is upright on
    // screen; Vision is told which way up the photo is, and answers in that upright photo.
    func look(at frame: CVPixelBuffer, tilt: Double?) -> Sighting {
        let lean = settleHold(at: tilt)
        // Held a quarter turn clockwise, the screen's left edge is the photo's top, which is what .right says.
        let orientation: CGImagePropertyOrientation = [.up, .right, .down, .left][turns]
        // The picture's size the way it's seen, which is on its side when the phone is.
        let width = CGFloat(CVPixelBufferGetWidth(frame)), height = CGFloat(CVPixelBufferGetHeight(frame))
        let size = turns % 2 == 1 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        return Sighting(subject: subject(in: VNImageRequestHandler(cvPixelBuffer: frame, orientation: orientation), size: size),
                        scene: scene(in: frame, lean: lean), turns: turns)
    }

    // Which way up the phone is held: the quarter turn its tilt is nearest, changed only once the tilt
    // is within 30° of another, so a diagonal hold doesn't flip between two. Held flat, the last hold
    // stands. Returns how far the phone leans from that hold, clockwise.
    private func settleHold(at tilt: Double?) -> Double? {
        guard let tilt else { return nil }
        let nearest = (tilt / (.pi / 2)).rounded()
        if abs(tilt - nearest * .pi / 2) < .pi / 6 { turns = ((Int(nearest) % 4) + 4) % 4 }
        var lean = tilt - Double(turns) * .pi / 2
        if lean > .pi { lean -= 2 * .pi }
        if lean < -.pi { lean += 2 * .pi }
        return lean
    }

    // The scene is only read within 20° of level: a level line in the world then crosses the frame at
    // the phone's lean, which is how the horizon is told from other edges. Held flat, as over a table,
    // only symmetry means anything.
    private func scene(in frame: CVPixelBuffer, lean: Double?) -> SceneLayout {
        if let lean, abs(lean) > 0.35 { return SceneLayout() }
        guard let grid = SceneGrid(frame: frame, turns: turns) else { return SceneLayout() }
        // Leaning the phone clockwise turns the picture the other way.
        let reading = SceneAnalyzer.read(grid, slope: lean.map { -tan($0) })
        // Counted as symmetrical from a score of 0.55, until it drops below 0.45.
        isSymmetrical = reading.symmetry >= (isSymmetrical ? 0.45 : 0.55)
        return SceneLayout(horizon: reading.horizon.map { CGFloat($0) }, meetingPoint: reading.meetingPoint,
                           axis: isSymmetrical ? CGFloat(reading.axis) : nil, mirrorLine: reading.mirrorLine.map { CGFloat($0) },
                           ring: reading.ring, opening: reading.opening)
    }

    // Vision reports results with a bottom-left origin. Each request runs on its own, so one failing
    // leaves the others' results.
    private func subject(in handler: VNImageRequestHandler, size: CGSize) -> Subject? {
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        let faces = VNDetectFaceLandmarksRequest()
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        for request in [saliency, faces, people] as [VNImageBasedRequest] { try? handler.perform([request]) }
        let objects = saliency.results?.first?.salientObjects?.map(\.boundingBox) ?? []
        let found = (faces.results ?? []).sorted { $0.boundingBox.height > $1.boundingBox.height }
        guard let nearest = found.first else {
            facing = nil
            // The salient object nearest the middle of the screen, which is usually what the phone is pointed at.
            return objects.min(by: { Self.rank($0) < Self.rank($1) }).map { Subject(box: Self.upright($0)) }
        }
        // The photo is of the nearest person and anyone about as near: a face at least 60% as tall.
        // Smaller faces belong to people in the background.
        let group = found.filter { $0.boundingBox.height >= nearest.boundingBox.height * 0.6 }
        let bodies = people.results?.map(\.boundingBox) ?? []
        var box = CGRect.null, face = CGRect.null
        for person in group {
            box = box.union(Self.body(of: person.boundingBox, people: bodies, objects: objects))
            face = face.union(person.boundingBox)
        }
        // A group faces every which way, so only someone alone gets room in front of them.
        if group.count == 1 { updateFacing(nearest) } else { facing = nil }
        // A body can be reported past the frame's edge; what the frame shows of it ends there.
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        // The eyes of whoever has them least open, so one person blinking shows.
        let eyes = group.compactMap { EyeCheck.openness(of: $0, in: size) }.min()
        return Subject(box: Self.upright(box.intersection(frame)), face: Self.upright(face.intersection(frame)), facing: facing, people: group.count, eyes: eyes)
    }

    // The person's whole figure as far as the frame shows it: the detected body around the face, else
    // the standout object around it, else a head-and-shoulders guess from the face alone.
    private static func body(of face: CGRect, people: [CGRect], objects: [CGRect]) -> CGRect {
        let middle = CGPoint(x: face.midX, y: face.midY)
        let largest: ([CGRect]) -> CGRect? = { boxes in
            boxes.filter { $0.contains(middle) }.max { $0.width * $0.height < $1.width * $1.height }
        }
        if let body = largest(people) ?? largest(objects) { return body.union(face) }
        let guess = CGRect(x: face.midX - face.width * 1.3, y: face.minY - face.height * 2, width: face.width * 2.6, height: face.height * 3.3)
        return guess.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    // Which way the person faces on screen, from where the nose sits across the outline of the face:
    // near the middle when they look at the camera, toward one side when they turn that way. A side is
    // held until the nose is clearly back near the middle, so the guide doesn't swap sides at the edge.
    // Checked against portraits of people facing each way, and their mirror images.
    private func updateFacing(_ face: VNFaceObservation) {
        guard let across = Self.turn(of: face) else { facing = nil; return }
        switch facing {
        case .right: if across < 0.55 { facing = nil }
        case .left: if across > 0.45 { facing = nil }
        case nil: if across > 0.65 { facing = .right } else if across < 0.35 { facing = .left }
        }
    }

    // How far the face is turned, from 0 for fully left on screen to 1 for fully right. In full profile
    // the outline no longer spans the face, so Vision's own reading of the turn decides: positive is right.
    static func turn(of face: VNFaceObservation) -> CGFloat? {
        if let yaw = face.yaw?.doubleValue, abs(yaw) > 1.4 { return yaw > 0 ? 1 : 0 }
        return noseAcrossFace(face)
    }

    // How far across the face's outline the nose sits, from 0 at its left edge on screen to 1 at its right.
    static func noseAcrossFace(_ face: VNFaceObservation) -> CGFloat? {
        guard let nose = face.landmarks?.nose?.normalizedPoints, !nose.isEmpty,
              let outline = face.landmarks?.faceContour?.normalizedPoints.map(\.x),
              let left = outline.min(), let right = outline.max(), right - left > 0.05 else { return nil }
        return (nose.map(\.x).reduce(0, +) / CGFloat(nose.count) - left) / (right - left)
    }

    // Vision's bottom-left origin to the screen's top-left.
    private static func upright(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    // The box's distance from the middle, zero when it covers the middle, then the larger box first.
    private static func rank(_ box: CGRect) -> (CGFloat, CGFloat) {
        let dx = max(box.minX - 0.5, 0.5 - box.maxX, 0)
        let dy = max(box.minY - 0.5, 0.5 - box.maxY, 0)
        return (hypot(dx, dy), -box.width * box.height)
    }
}

// Holds a reading back until it has been seen three times running in about the same place, and keeps
// it through a few missed frames after that, so a guess from one odd frame never moves the guide.
struct Steady<Value> {
    private var last: Value?
    private var shown: Value?
    private var hits = 0
    private var misses = 0

    mutating func update(_ value: Value?, within tolerance: CGFloat, distance: (Value, Value) -> CGFloat) -> Value? {
        guard let value else {
            misses += 1
            if misses > 3 { (last, shown, hits) = (nil, nil, 0) }
            return shown
        }
        misses = 0
        if let last, distance(last, value) < tolerance {
            hits += 1
        } else {
            // A jump starts the count over, and nothing shows until the new place holds.
            (hits, shown) = (1, nil)
        }
        last = value
        if hits >= 3 { shown = value }
        return shown
    }
}
