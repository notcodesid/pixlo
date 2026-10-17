import CoreGraphics
import Foundation

// Where the main subject should sit: inside the vision model's suggested area when there is one,
// otherwise centered and filling most of the frame without touching its edges.
struct FramingGuide: Equatable {
    static let levelTolerance = 2 * Double.pi / 180
    let subject: CGRect // Normalized, top-left origin, in the visible part of the frame.
    let target: CGRect
    // Each below 1 once that part is close enough: the subject's center within 7% of the frame
    // from the target's, and its size within 30% of the target's.
    let offsetError: Double
    let sizeError: Double
    let isTooSmall: Bool

    init(subject: CGRect, suggested area: CGRect? = nil) {
        self.subject = subject
        // Moving the phone changes the subject's position and size, not its shape, so fit its proportions into the area.
        let area = area ?? CGRect(x: 0.14, y: 0.19, width: 0.72, height: 0.62)
        let scale = min(area.width / max(subject.width, 0.01), area.height / max(subject.height, 0.01))
        let size = CGSize(width: subject.width * scale, height: subject.height * scale)
        target = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        offsetError = Double(hypot(subject.midX - target.midX, subject.midY - target.midY) / 0.07)
        sizeError = Double(abs(log(scale)) / log(1.3))
        isTooSmall = scale > 1
    }

    // How close the shot is, from 0 to 1: the average of how close each part is, counting the
    // phone's tilt whenever it can be read.
    func closeness(tilt: Double?) -> Double {
        let errors = [offsetError, sizeError] + (tilt.map { [abs($0) / Self.levelTolerance] } ?? [])
        return errors.map { 1 / max($0, 1) }.reduce(0, +) / Double(errors.count)
    }

    // Holds a state until its value clearly crosses back, so the guide doesn't flicker at the edge.
    static func latch(_ isOn: Bool, _ value: Double, on: Double, off: Double) -> Bool {
        value < (isOn ? off : on)
    }
}

// The one next move, fixing one part at a time: where the subject sits, then its size, then the phone's tilt.
enum FramingHint: Equatable {
    case turn(angle: Double) // Point the phone this way: radians on screen, clockwise from right.
    case closer
    case back
    case straighten(clockwise: Bool)
    case linedUp

    // aspect is the visible frame's width over its height, so the arrow matches the screen's proportions.
    init(guide: FramingGuide, isCentered: Bool, isSized: Bool, tilt: Double?, isLevel: Bool, aspect: CGFloat) {
        if !isCentered {
            // Pointing toward the subject moves it the other way on screen, onto the target.
            self = .turn(angle: Double(atan2(guide.subject.midY - guide.target.midY,
                                             (guide.subject.midX - guide.target.midX) * aspect)))
        } else if !isSized {
            self = guide.isTooSmall ? .closer : .back
        } else if let tilt, !isLevel {
            // Positive tilt means the phone is turned clockwise.
            self = .straighten(clockwise: tilt < 0)
        } else {
            self = .linedUp
        }
    }
}

extension CGRect {
    func scaled(to size: CGSize) -> CGRect {
        CGRect(x: minX * size.width, y: minY * size.height, width: width * size.width, height: height * size.height)
    }

    func interpolated(to other: CGRect, by amount: CGFloat) -> CGRect {
        CGRect(x: minX + (other.minX - minX) * amount, y: minY + (other.minY - minY) * amount,
               width: width + (other.width - width) * amount, height: height + (other.height - height) * amount)
    }
}
