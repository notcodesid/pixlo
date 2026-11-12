import SwiftUI

// Hand-drawn strokes like the app icon's: lines bow and wiggle a little off true, box sides cross at
// the corners, and circles overlap where they close. Each wobble comes from a fixed seed and follows
// the shape's own proportions, so it stays put as the shape moves and resizes.

// A circle drawn in one stroke that runs past its start, or a closed one for filling.
struct DoodleCircle: Shape {
    var seed = 0.0
    var inset: CGFloat = 0
    var isClosed = false

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - inset
        // Starts at the top and goes clockwise, so a trimmed stroke fills like a clock hand.
        let sweep = isClosed ? 2 * Double.pi : 2 * Double.pi + 0.55
        let drift: CGFloat = isClosed ? 0 : 2
        let points = (0...72).map { step in
            let t = Double(step) / 72
            let angle = -Double.pi / 2 + sweep * t
            // Whole waves around the loop, so a closed circle meets itself.
            let wave = 0.6 * sin(3 * angle + seed) + 0.4 * sin(5 * angle + 2 * seed)
            let r = radius + 0.9 * CGFloat(wave) + drift * CGFloat(t - 0.5)
            return CGPoint(x: center.x + r * CGFloat(cos(angle)), y: center.y + r * CGFloat(sin(angle)))
        }
        var path = Path()
        path.addCurve(through: points)
        if isClosed { path.closeSubpath() }
        return path
    }
}

// A box sketched as four strokes whose ends cross at the corners.
struct DoodleRect: Shape {
    var seed = 0.0

    func path(in rect: CGRect) -> Path {
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        var path = Path()
        for side in 0..<4 {
            path.addDoodleLine(from: corners[side], to: corners[(side + 1) % 4], seed: seed + Double(side) * 2.1, overshoot: 3)
        }
        return path
    }
}

// Corner marks, each two short strokes that cross a little at the corner.
struct DoodleCorners: Shape {
    let length: CGFloat
    var seed = 0.0

    func path(in rect: CGRect) -> Path {
        let corners: [(x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat)] = [
            (rect.minX, rect.minY, 1, 1), (rect.maxX, rect.minY, -1, 1), (rect.maxX, rect.maxY, -1, -1), (rect.minX, rect.maxY, 1, -1),
        ]
        var path = Path()
        for (index, corner) in corners.enumerated() {
            let seed = seed + Double(index) * 1.3
            path.addDoodleLine(from: CGPoint(x: corner.x - corner.dx * 2.5, y: corner.y),
                               to: CGPoint(x: corner.x + corner.dx * length, y: corner.y), seed: seed)
            path.addDoodleLine(from: CGPoint(x: corner.x, y: corner.y - corner.dy * 2.5),
                               to: CGPoint(x: corner.x, y: corner.y + corner.dy * length), seed: seed + 0.7)
        }
        return path
    }
}

// One stroke through the middle of its frame, from side to side or from top to bottom.
struct DoodleLine: Shape {
    let isUpright: Bool
    var seed = 0.0

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addDoodleLine(from: isUpright ? CGPoint(x: rect.midX, y: rect.minY) : CGPoint(x: rect.minX, y: rect.midY),
                           to: isUpright ? CGPoint(x: rect.midX, y: rect.maxY) : CGPoint(x: rect.maxX, y: rect.midY), seed: seed)
        return path
    }
}

// A stick figure: a round head, a body, and arms and legs out a little.
struct DoodlePerson: Shape {
    var seed = 0.0

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        let head = min(rect.width * 0.46, rect.height * 0.27)
        var path = DoodleCircle(seed: seed).path(in: CGRect(x: rect.midX - head / 2, y: rect.minY, width: head, height: head))
        let neck = CGPoint(x: rect.midX, y: rect.minY + head), hip = point(0.5, 0.64)
        let shoulders = CGPoint(x: rect.midX, y: neck.y + rect.height * 0.07)
        path.addDoodleLine(from: neck, to: hip, seed: seed + 1)
        path.addDoodleLine(from: shoulders, to: point(0.08, 0.5), seed: seed + 2)
        path.addDoodleLine(from: shoulders, to: point(0.92, 0.5), seed: seed + 3)
        path.addDoodleLine(from: hip, to: point(0.16, 1), seed: seed + 4)
        path.addDoodleLine(from: hip, to: point(0.84, 1), seed: seed + 5)
        return path
    }
}

// The grid button's #: two leaning uprights and two crossbars.
struct DoodleHash: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.addDoodleLine(from: point(0.44, 0.06), to: point(0.30, 0.94), seed: 0.4)
        path.addDoodleLine(from: point(0.74, 0.06), to: point(0.60, 0.94), seed: 1.4)
        path.addDoodleLine(from: point(0.06, 0.36), to: point(0.94, 0.33), seed: 2.2)
        path.addDoodleLine(from: point(0.06, 0.67), to: point(0.94, 0.64), seed: 3.1)
        return path
    }
}

extension Path {
    // A line that bows, leans and wiggles a little sideways, and runs overshoot points past each end.
    mutating func addDoodleLine(from start: CGPoint, to end: CGPoint, seed: Double, overshoot: CGFloat = 0) {
        let length = max(hypot(end.x - start.x, end.y - start.y), 1)
        let along = CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length)
        let total = length + 2 * overshoot
        let bow = min(2.5, total * 0.012) * (sin(seed * 12.99) < 0 ? -1 : 1)
        let lean = min(2, total * 0.05) * (cos(seed * 7.31) < 0 ? -1 : 1)
        let wiggle = min(1, total * 0.03)
        let steps = max(4, Int(total / 5))
        let points = (0...steps).map { step in
            let t = Double(step) / Double(steps)
            let wave = 0.6 * sin(8.2 * t + seed) + 0.4 * sin(18.3 * t + 1.7 * seed)
            let side = bow * CGFloat(sin(.pi * t)) + lean * CGFloat(t - 0.5) + wiggle * CGFloat(wave)
            let distance = total * CGFloat(t) - overshoot
            return CGPoint(x: start.x + along.x * distance - along.y * side, y: start.y + along.y * distance + along.x * side)
        }
        addCurve(through: points)
    }

    // A smooth curve through points, with quadratic segments meeting halfway between them.
    mutating func addCurve(through points: [CGPoint]) {
        guard let first = points.first, let last = points.last else { return }
        move(to: first)
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        addLine(to: last)
    }
}
