import Foundation
import simd

// How far the phone is from where a shot was framed, the way the person holding it would be told:
// distances to move the phone in meters, and angles to turn it in radians. Left, down, back, and
// counterclockwise are negative.
struct HandoffOffset: Equatable {
    var right: Float
    var up: Float
    var forward: Float
    var turnRight: Float
    var tiltUp: Float
    var rollClockwise: Float

    // Both are ARKit camera transforms in the same world. ARKit's camera space is fixed to the phone:
    // +x runs down its long side toward the Home button end, +y toward its right edge, and +z out of
    // the screen. So with the screen facing the person, right is +y, up is -x, and forward is -z.
    init(from current: simd_float4x4, to reference: simd_float4x4) {
        // The camera the shot was framed with, seen from the camera now.
        let framed = current.inverse * reference
        let position = framed.columns.3
        right = position.y
        up = -position.x
        forward = -position.z
        // Where that camera looked, and which way the top of the phone pointed.
        let aim = -framed.columns.2
        turnRight = atan2(aim.y, -aim.z)
        tiltUp = atan2(-aim.x, -aim.z)
        let top = -framed.columns.0
        rollClockwise = atan2(top.y, -top.x)
    }

    var distance: Float { (right * right + up * up + forward * forward).squareRoot() }
    var angle: Float { max((turnRight * turnRight + tiltUp * tiltUp).squareRoot(), abs(rollClockwise)) }
}

// The one next thing to tell the person holding the phone, fixing one part at a time: where the phone
// is, then how far forward or back, then where it points, then its tilt.
enum HandoffMove: Equatable {
    case shift(right: Float, up: Float)
    case step(forward: Float)
    case aim(right: Float, up: Float)
    case straighten(clockwise: Bool)
    case hold

    // Close enough is within 10 cm sideways, 15 cm forward or back, and 3° of aim and tilt. Once
    // matched, each is allowed half as much again, so the match doesn't flicker at the edge.
    init(_ offset: HandoffOffset, isMatched: Bool) {
        let slack: Float = isMatched ? 1.5 : 1
        let degrees = Float.pi / 180
        if (offset.right * offset.right + offset.up * offset.up).squareRoot() > 0.10 * slack {
            self = .shift(right: offset.right, up: offset.up)
        } else if abs(offset.forward) > 0.15 * slack {
            self = .step(forward: offset.forward)
        } else if (offset.turnRight * offset.turnRight + offset.tiltUp * offset.tiltUp).squareRoot() > 3 * degrees * slack {
            self = .aim(right: offset.turnRight, up: offset.tiltUp)
        } else if abs(offset.rollClockwise) > 3 * degrees * slack {
            self = .straighten(clockwise: offset.rollClockwise > 0)
        } else {
            self = .hold
        }
    }

    // What to say, in words a stranger handed the phone can follow. Distances are rounded to 5 cm.
    var text: String {
        func centimeters(_ meters: Float) -> Int { max(5, Int((abs(meters) * 20).rounded()) * 5) }
        switch self {
        case .shift(let right, let up):
            var parts: [String] = []
            if abs(right) >= 0.05 { parts.append("\(centimeters(right)) cm \(right > 0 ? "right" : "left")") }
            if abs(up) >= 0.05 { parts.append("\(centimeters(up)) cm \(up > 0 ? "up" : "down")") }
            return "Move the phone " + parts.joined(separator: " and ")
        case .step(let forward):
            return "\(forward > 0 ? "Step forward" : "Step back") \(centimeters(forward)) cm"
        case .aim(let right, let up):
            if abs(right) >= abs(up) { return right > 0 ? "Turn a little right" : "Turn a little left" }
            return up > 0 ? "Tilt up a little" : "Tilt down a little"
        case .straighten:
            return "Straighten the phone"
        case .hold:
            return "Hold still"
        }
    }
}
