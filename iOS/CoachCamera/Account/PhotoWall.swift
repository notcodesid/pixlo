import SwiftUI

// A wall of photos the camera pulls back from: each photo sits at a depth, and its size and place
// on screen follow 1 / (its depth − the camera's). The camera starts deep in the wall and eases back
// until the photos settle into a loose pile, then the timeline stops. With Reduce Motion it starts
// settled.
struct PhotoWall: View {
    /// When the photos have settled, in seconds from when the wall appears.
    static let settleTime = 3.6

    /// What shows between the photos.
    var background: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    @State private var isSettled = false

    private static let photoCount = 40
    private static let tiles = makeTiles()

    var body: some View {
        TimelineView(.animation(paused: isSettled)) { timeline in
            let t = reduceMotion ? Self.settleTime : timeline.date.timeIntervalSince(start)
            Canvas { context, size in draw(in: &context, size: size, at: t) }
        }
        .background(background)
        .task {
            start = .now
            if reduceMotion { isSettled = true; return }
            try? await Task.sleep(for: .seconds(Self.settleTime + 0.1))
            isSettled = true
        }
    }

    private struct Tile {
        let x: Double, y: Double, depth: Double
        let width: Double, height: Double
        let photo: Int
    }

    // Where the camera is along the wall: from 4.2 deep back to 0, easing in and out.
    private static func camera(at t: Double) -> Double {
        let p = min(max(t / settleTime, 0), 1)
        let eased = p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
        return 4.2 * (1 - eased)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, at t: Double) {
        // The design's space is 390 points wide; the pile's middle sits 300 points down a 844-point screen.
        let unit = size.width / 390
        let centerX = size.width / 2, centerY = size.height * 300 / 844
        let camera = Self.camera(at: t)
        let bounds = CGRect(origin: .zero, size: size)
        var resolved: [Int: GraphicsContext.ResolvedImage] = [:]
        for tile in Self.tiles {
            let dz = tile.depth - camera
            guard dz > 0.05 else { continue }
            // Far photos fade in; the nearest fade out just before they'd fill the screen.
            let opacity = smoothstep(3.4, 2.5, dz) * smoothstep(0.18, 0.32, dz)
            guard opacity > 0.001 else { continue }
            let f = 1 / dz
            let w = tile.width * f * unit, h = tile.height * f * unit
            let rect = CGRect(x: centerX + tile.x * 195 * f * unit - w / 2, y: centerY + tile.y * 195 * f * unit - h / 2, width: w, height: h)
            guard rect.intersects(bounds) else { continue }
            let image = resolved[tile.photo] ?? context.resolve(Image(String(format: "Welcome/W%02d", tile.photo)))
            resolved[tile.photo] = image
            context.drawLayer { layer in
                layer.opacity = opacity
                layer.clip(to: Path(roundedRect: rect, cornerRadius: 5.5 * f * unit, style: .continuous))
                // Fills the photo's frame, cropping the picture's longer side.
                let picture = image.size
                let scale = max(rect.width / max(picture.width, 1), rect.height / max(picture.height, 1))
                let fill = CGSize(width: picture.width * scale, height: picture.height * scale)
                layer.draw(image, in: CGRect(x: rect.midX - fill.width / 2, y: rect.midY - fill.height / 2, width: fill.width, height: fill.height))
            }
        }
    }

    private func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // 200 photos at depths from 0.35 to 11.35, spread around the middle with a little room at its
    // centre, drawn farthest first. Fixed by a seed, so the pile looks the same every time.
    private static func makeTiles() -> [Tile] {
        var random = SeededRandom(seed: 6)
        let count = 200, span = 11.0
        let widths: [Double] = [62, 76, 90, 104, 120], aspects: [Double] = [0.75, 1, 1.25, 1.33, 0.8]
        var tiles: [Tile] = []
        for i in 0..<count {
            var x = 0.0, y = 0.0
            repeat {
                x = (random.next() * 2 - 1) * 1.6
                y = (random.next() * 2 - 1) * 1.9
            } while hypot(x, y * 0.8) < 0.3
            let width = widths[Int(random.next() * Double(widths.count))]
            let aspect = aspects[Int(random.next() * Double(aspects.count))]
            let depth = 0.35 + Double(i) / Double(count) * span + random.next() * 0.05
            tiles.append(Tile(x: x, y: y, depth: depth, width: width, height: (width * aspect).rounded(), photo: i % photoCount + 1))
        }
        return tiles.sorted { $0.depth > $1.depth }
    }
}

// A small fixed-seed generator (SplitMix64), for a layout that's the same on every launch.
private struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    /// A number in 0..<1.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
