import CoreGraphics
import Foundation

// What the camera sees as the subject. Boxes are normalized to the frame the way the photo will be
// seen, upright however the phone is held, with a top-left origin. A person comes with their face,
// and the way they face in the photo once they turn clearly to one side.
struct Subject: Sendable, Equatable {
    enum Facing: Sendable { case left, right }
    var box: CGRect
    var face: CGRect?
    var facing: Facing?
    // How many people the box holds: none for an object, and more than one for a group, whose face is
    // the box around all their faces.
    var people = 0
}

// What the frame holds besides a subject, as shares of the frame from its top-left corner, the way the
// photo will be seen.
struct SceneLayout: Sendable, Equatable {
    // A circle that shows nearly all the way round. The radius is a share of the frame's width.
    struct Ring: Sendable, Equatable {
        var center: CGPoint
        var radius: CGFloat
    }
    var horizon: CGFloat? // The height of the horizon, or of another line that crosses the whole frame under open sky.
    var meetingPoint: CGPoint? // Where leading lines, like rails or the two sides of a pier, run together.
    var axis: CGFloat? // The upright line a symmetrical frame mirrors about.
    var mirrorLine: CGFloat? // The level line a reflection mirrors about: the waterline.
    var ring: Ring? // A wheel, a round window, a cup seen from above.
    var opening: CGRect? // A bright view with a dark surround, as through a window or a doorway.
}

// One look at the frame: the subject, if there is one, and the scene around it. turns is how the phone
// is held, in quarter turns clockwise from upright: 1 with its top to the right, 3 with its top to the
// left. Everything in a look is given in the frame as the photo will be seen in that hold.
struct Sighting: Sendable, Equatable {
    var subject: Subject?
    var scene = SceneLayout()
    var turns = 0
}

// Which composition the guide aims for. Most place the subject: off-center at a different distance
// from the middle for each, in the middle, filling the frame, or small with space around it. The rest
// place one thing of the scene's own, like the horizon or where leading lines meet, and need the scene
// to have it. Each comes with its own lines on the viewfinder. Auto offers centered and rule of thirds
// and takes whichever the subject is already nearest, so the next move is always the shortest one.
// The raw values are saved, so the first six keep their old names.
enum Composition: String, CaseIterable {
    case auto, thirds, golden, spiral, triangles, center, close, space, facing, lines, frame, mirror, water, sky, circle

    // A plain name for the picker, for someone who doesn't know the rules by name.
    var title: String {
        switch self {
        case .auto: "Auto"
        case .thirds: "Side"
        case .golden: "Off-center"
        case .spiral: "Curve"
        case .triangles: "Corner"
        case .center: "Middle"
        case .close: "Close"
        case .space: "Space"
        case .facing: "Facing"
        case .lines: "Lines"
        case .frame: "Frame"
        case .mirror: "Mirror"
        case .water: "Water"
        case .sky: "Sky"
        case .circle: "Circle"
        }
    }

    // One plain line under the picker: what to do, and what it does for the photo.
    var summary: String {
        switch self {
        case .auto: "Pixlo picks for you."
        case .thirds: "Put it to one side. Looks natural."
        case .golden: "Put it a bit off the middle. Looks calm."
        case .spiral: "Your eye curls into it. Good for big views."
        case .triangles: "Lines run corner to corner. Feels lively."
        case .center: "Put it right in the middle. Good for faces."
        case .close: "Get close so it fills the photo."
        case .space: "Keep it small, with lots of empty space."
        case .facing: "Leave space in front of them."
        case .lines: "Lines lead into the photo. Adds depth."
        case .frame: "Shoot through a door or window."
        case .mirror: "Both sides match. Looks neat."
        case .water: "Show it and its reflection."
        case .sky: "Keep the horizon high or low."
        case .circle: "Put the round shape in the middle."
        }
    }

    // The plain name for a rule's proper name as saved with a photo, so the gallery uses the picker's
    // words: Centered is Middle, Golden triangles is Corner. Photos from earlier builds saved the same
    // names. A photo placed where leading lines meet is saved as "Vanishing point", which is Lines too.
    static func title(forRule rule: String) -> String {
        if rule == "Vanishing point" { return Composition.lines.title }
        return allCases.first { $0 != .auto && $0.ruleName == rule }?.title ?? rule
    }

    // The rule's proper name, for VoiceOver and saved with the photo.
    var ruleName: String {
        switch self {
        case .auto, .thirds: "Rule of thirds"
        case .golden: "Golden ratio"
        case .spiral: "Golden spiral"
        case .triangles: "Golden triangles"
        case .center: "Centered"
        case .close: "Fill the frame"
        case .space: "Negative space"
        case .facing: "Lead room"
        case .lines: "Leading lines"
        case .frame: "Frame within a frame"
        case .mirror: "Symmetry"
        case .water: "Reflection"
        case .sky: "Horizon"
        case .circle: "Circular"
        }
    }

    // For a composition about one thing of the scene's own, what to point the phone at while the scene
    // doesn't have it. Nil for the ones that place a subject.
    var tip: String? {
        switch self {
        case .lines: "Point at a road, rails or a path"
        case .frame: "Point through a door, window or arch"
        case .mirror: "Point at something that matches on both sides"
        case .water: "Point at water with a reflection"
        case .sky: "Point at the sea, a field or a skyline"
        case .circle: "Point at something round, like a wheel"
        default: nil
        }
    }

    // Whether it places one thing of the scene's own rather than a subject.
    var isAboutScene: Bool { tip != nil }

    // Whether the subject's size is the point of it, so the subject is always what's placed.
    var isAboutSize: Bool { self == .close || self == .space }

    // The scene with only what this composition places, or nil when the scene doesn't have it. The
    // compositions that place a subject take the whole scene, for when there's no subject.
    func keeping(_ scene: SceneLayout) -> SceneLayout? {
        var kept = SceneLayout()
        switch self {
        case .lines: kept.meetingPoint = scene.meetingPoint
        case .frame: kept.opening = scene.opening
        case .mirror: kept.axis = scene.axis
        case .water: kept.mirrorLine = scene.mirrorLine
        case .sky: kept.horizon = scene.horizon
        case .circle: kept.ring = scene.ring
        default: return scene
        }
        return kept == SceneLayout() ? nil : kept
    }

    var next: Composition {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }

    // Centered, filling most of the frame without touching its edges.
    static let centered = CGRect(x: 0.14, y: 0.19, width: 0.72, height: 0.62)
    // Close: centered and filling nearly all of the frame.
    static let filled = CGRect(x: 0.04, y: 0.04, width: 0.92, height: 0.92)

    // How far from the frame's edges the subject's middle goes, as a share of the frame; nil for the
    // middle. Thirds uses the third lines. Golden uses the golden ratio's lines, a little nearer the
    // middle. Spiral uses the eye of a golden spiral fitted to the frame, nearer the corner. Diagonal
    // uses the points where lines from two corners meet the frame's diagonal at right angles (golden
    // triangles), which depend on the frame's shape. aspect is the frame's width over its height.
    // Close fills the frame, but a horizon behind it still goes on a third. Of the scene's own things,
    // leading lines, a reflection's waterline and the horizon go on a third; an axis, an opening and a
    // ring go in the middle.
    private func inset(aspect: CGFloat) -> CGFloat? {
        switch self {
        case .auto, .thirds, .close, .space, .facing, .lines, .water, .sky: return 1.0 / 3
        case .golden: return 0.382
        case .spiral: return 0.2764
        case .triangles: return aspect * aspect / (aspect * aspect + 1)
        case .center, .frame, .mirror, .circle: return nil
        }
    }

    // The areas a subject may sit in, normalized to the visible frame. A tall subject, like a standing
    // person, goes on the left or right line at full height, and a compact one on any of the four
    // points where the lines cross, smaller, with the scene around it. Space puts either on a crossing
    // point, small; someone standing on a lower one, under open space. Close has one area, filling the frame.
    // A person turned to one side gets lead room: only the places on the side they face away from, so
    // the space is in front of them. Auto then leaves the middle too. Auto keeps to the middle for
    // what belongs there: a group of people, or a scene that mirrors left to right.
    private func areas(isTall: Bool, aspect: CGFloat, facing: Subject.Facing?, belongsInMiddle: Bool) -> [CGRect] {
        if self == .close { return [Self.filled] }
        guard let inset = inset(aspect: aspect), !(self == .auto && belongsInMiddle) else { return [Self.centered] }
        let lines = [inset, 1 - inset]
        let places: [CGRect]
        if self == .space {
            places = (isTall ? [lines[1]] : lines).flatMap { y in lines.map { x in CGRect(x: x - 0.08, y: y - 0.1, width: 0.16, height: 0.2) } }
        } else {
            let columns = lines.map { CGRect(x: $0 - 0.25, y: 0.19, width: 0.5, height: 0.62) }
            let points = isTall ? [] : lines.flatMap { y in lines.map { x in CGRect(x: x - 0.22, y: y - 0.165, width: 0.44, height: 0.33) } }
            places = columns + points
        }
        guard let facing else { return (self == .auto ? [Self.centered] : []) + places }
        return places.filter { facing == .right ? $0.midX < 0.5 : $0.midX > 0.5 }
    }

    // How far down the frame a person's eyes go in a close portrait: the composition's upper line.
    func eyeLine(aspect: CGFloat) -> CGFloat { inset(aspect: aspect) ?? 1.0 / 3 }

    // The area whose middle is nearest the subject's. The current one is kept until another is clearly
    // nearer, so the target doesn't jump between placements.
    func area(for subject: CGRect, isTall: Bool, aspect: CGFloat, facing: Subject.Facing?, belongsInMiddle: Bool,
              keeping current: CGRect?) -> CGRect {
        let areas = areas(isTall: isTall, aspect: aspect, facing: facing, belongsInMiddle: belongsInMiddle)
        func distance(_ area: CGRect) -> CGFloat { hypot((subject.midX - area.midX) * aspect, subject.midY - area.midY) }
        let nearest = areas.min { distance($0) < distance($1) } ?? Self.centered
        if let current, areas.contains(current), distance(current) - distance(nearest) < 0.08 { return current }
        return nearest
    }

    // Where one of the scene's own lines may go, as shares of the frame: on either of the composition's
    // lines, and in the middle too when that's allowed. Center has only the middle.
    func stops(aspect: CGFloat, withMiddle: Bool) -> [CGFloat] {
        guard let inset = inset(aspect: aspect) else { return [0.5] }
        return [inset, 1 - inset] + (withMiddle ? [0.5] : [])
    }

    // The stop nearest a position, keeping the current one until another is clearly nearer.
    static func nearest(_ stops: [CGFloat], to position: CGFloat, keeping current: CGFloat?) -> CGFloat {
        let nearest = stops.min { abs($0 - position) < abs($1 - position) } ?? 0.5
        if let current, stops.contains(current), abs(current - position) - abs(nearest - position) < 0.08 { return current }
        return nearest
    }

    // The lines to draw for the area the subject is aimed at, turned so they pass through it. Without
    // a subject, a chosen composition still shows its lines; Auto shows them only while aiming off-center.
    func lines(for area: CGRect?, aspect: CGFloat) -> CompositionLines? {
        guard let inset = inset(aspect: aspect) else { return nil }
        if self == .auto {
            guard let area, abs(area.midX - 0.5) > 0.01 || abs(area.midY - 0.5) > 0.01 else { return nil }
        }
        let left = (area?.midX ?? 1) < 0.5, top = (area?.midY ?? 1) < 0.5
        switch self {
        case .spiral: return .spiral(left: left, top: top)
        case .triangles: return .triangles(falling: left == top)
        default: return .grid(inset)
        }
    }
}

// The composition lines on the viewfinder.
enum CompositionLines: Equatable {
    case grid(CGFloat) // Two lines each way, this share of the frame in from its edges.
    case triangles(falling: Bool) // The diagonal from the top-left corner, or from the bottom-left.
    case spiral(left: Bool, top: Bool) // The corner the spiral winds into.

    // The same lines as the screen has to draw them. The screen stays upright while the phone is held at
    // this many quarter turns clockwise, where the screen's left edge is the top of the photo at one
    // turn, and its right edge at three.
    func onScreen(turns: Int) -> CompositionLines {
        switch (self, ((turns % 4) + 4) % 4) {
        case (.triangles(let falling), 1), (.triangles(let falling), 3): return .triangles(falling: !falling)
        case (.spiral(let left, let top), 1): return .spiral(left: top, top: !left)
        case (.spiral(let left, let top), 2): return .spiral(left: !left, top: !top)
        case (.spiral(let left, let top), 3): return .spiral(left: !top, top: left)
        default: return self
        }
    }
}

// Where the main subject should sit within the suggested area.
struct FramingGuide: Equatable {
    // What's being placed: a subject, or with no subject something of the scene's own. A horizon is a
    // level band the width of the frame, an axis an upright one its height, and a point a small square.
    // A ring is the square around a circle, and an opening the bounds of a framed view.
    enum Kind {
        case subject, horizon, axis, point, ring, opening

        // On a screen held on its side, the horizon runs up the screen and an axis across it.
        func onScreen(turns: Int) -> Kind {
            guard turns % 2 != 0 else { return self }
            return self == .horizon ? .axis : self == .axis ? .horizon : self
        }
    }
    static let levelTolerance = 2 * Double.pi / 180
    let kind: Kind
    let subject: CGRect // Normalized, top-left origin, in the frame as the photo will be seen.
    let target: CGRect
    // Each below 1 once that part is close enough: the subject's center within 7% of the frame
    // from the target's, and its size within 30% of the target's.
    let offsetError: Double
    let sizeError: Double
    let isTooSmall: Bool

    // With a face, the target also moves up or down to put the eyes on eyeLine. That applies in full to
    // a close portrait, where the face is 30% or more of the subject's height, and fades out by 15%: a
    // full-length person is placed by their whole figure, which leaves modest headroom.
    init(subject: CGRect, suggested area: CGRect, face: CGRect? = nil, eyeLine: CGFloat = 1.0 / 3, kind: Kind = .subject) {
        self.kind = kind
        self.subject = subject
        // Moving the phone changes the subject's position and size, not its shape, so fit its proportions into the area.
        let scale = min(area.width / max(subject.width, 0.01), area.height / max(subject.height, 0.01))
        let size = CGSize(width: subject.width * scale, height: subject.height * scale)
        var top = area.midY - size.height / 2
        if let face {
            // The eyes sit a little above the middle of a face box.
            let eyes = (face.minY + face.height * 0.42 - subject.minY) / max(subject.height, 0.01)
            let onLine = min(max(eyeLine - eyes * size.height, 0.04), max(0.96 - size.height, 0.04))
            let closeness = min(max((face.height / max(subject.height, 0.01) - 0.15) / 0.15, 0), 1)
            top += (onLine - top) * closeness
        }
        target = CGRect(x: area.midX - size.width / 2, y: top, width: size.width, height: size.height)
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
    // From the frame as the photo will be seen to the screen, which stays upright while the phone is
    // held at this many quarter turns clockwise.
    func onScreen(turns: Int) -> CGRect {
        switch ((turns % 4) + 4) % 4 {
        case 1: return CGRect(x: minY, y: 1 - maxX, width: height, height: width)
        case 2: return CGRect(x: 1 - maxX, y: 1 - maxY, width: width, height: height)
        case 3: return CGRect(x: 1 - maxY, y: minX, width: height, height: width)
        default: return self
        }
    }

    func scaled(to size: CGSize) -> CGRect {
        CGRect(x: minX * size.width, y: minY * size.height, width: width * size.width, height: height * size.height)
    }

    func interpolated(to other: CGRect, by amount: CGFloat) -> CGRect {
        CGRect(x: minX + (other.minX - minX) * amount, y: minY + (other.minY - minY) * amount,
               width: width + (other.width - width) * amount, height: height + (other.height - height) * amount)
    }
}
