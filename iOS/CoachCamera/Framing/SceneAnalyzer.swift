import Accelerate
import CoreGraphics
import CoreVideo

// A frame shrunk to square cells of brightness and color, 72 across the short side and 96 along the
// long one: all that a scene's layout needs, and small enough to study on every frame. The grid is
// upright the way the photo will be seen, so it's 96 wide when the phone is held on its side.
struct SceneGrid {
    let width: Int, height: Int
    let luma: [Double] // Brightness from 0 to 255, a row at a time from the top.
    let blue: [Double] // The color channels Cb and Cr, centered on 128.
    let red: [Double]
}

extension SceneGrid {
    // From a camera frame, which is upright on screen, held at this many quarter turns clockwise.
    // Nil for a pixel format the camera wasn't asked for.
    init?(frame: CVPixelBuffer, turns: Int) {
        let across = 72, down = 96
        let format = CVPixelBufferGetPixelFormatType(frame)
        let isFullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard isFullRange || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        // Brightness is plane 0 at one byte a pixel. Color is plane 1 at half the size and two bytes a pixel.
        func cells(plane: Int, bytes: Int) -> [UInt8]? {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(frame, plane) else { return nil }
            let width = CVPixelBufferGetWidthOfPlane(frame, plane), height = CVPixelBufferGetHeightOfPlane(frame, plane)
            guard width >= across, height >= down else { return nil }
            var source = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                       rowBytes: CVPixelBufferGetBytesPerRowOfPlane(frame, plane))
            var cells = [UInt8](repeating: 0, count: across * down * bytes)
            let error = cells.withUnsafeMutableBytes { cells -> vImage_Error in
                var shrunk = vImage_Buffer(data: cells.baseAddress, height: vImagePixelCount(down),
                                           width: vImagePixelCount(across), rowBytes: across * bytes)
                let flags = vImage_Flags(kvImageHighQualityResampling)
                return bytes == 1 ? vImageScale_Planar8(&source, &shrunk, nil, flags) : vImageScale_CbCr8(&source, &shrunk, nil, flags)
            }
            return error == kvImageNoError ? cells : nil
        }
        guard let brightness = cells(plane: 0, bytes: 1), let color = cells(plane: 1, bytes: 2) else { return nil }
        // Which cell on screen an upright cell comes from. Held a quarter turn clockwise, the screen's
        // left edge is the top of the photo and its top edge the photo's right.
        let turns = ((turns % 4) + 4) % 4
        let width = turns % 2 == 1 ? down : across, height = turns % 2 == 1 ? across : down
        func onScreen(_ cell: Int) -> Int {
            let column = cell % width, row = cell / width
            switch turns {
            case 1: return (down - 1 - column) * across + row
            case 2: return (down - 1 - row) * across + (across - 1 - column)
            case 3: return column * across + (across - 1 - row)
            default: return cell
            }
        }
        // Video range keeps brightness within 16...235 and color within 16...240.
        func full(_ value: UInt8, isColor: Bool) -> Double {
            if isFullRange { return Double(value) }
            return isColor ? (Double(value) - 128) * 255 / 224 + 128 : (Double(value) - 16) * 255 / 219
        }
        let screen = (0..<(across * down)).map(onScreen)
        self.width = width
        self.height = height
        luma = screen.map { full(brightness[$0], isColor: false) }
        blue = screen.map { full(color[$0 * 2], isColor: true) }
        red = screen.map { full(color[$0 * 2 + 1], isColor: true) }
    }
}

// Reads a scene's layout from its grid: the horizon, the point that leading lines run to, and how
// alike the left and right halves are. Every threshold here was set against a few hundred varied
// sample photos, upright and wide, favoring no answer over a wrong one.
enum SceneAnalyzer {
    struct Reading {
        var horizon: Double? // As a share of the frame's height, from the top.
        var meetingPoint: CGPoint? // As shares of the frame, from its top-left corner.
        var axis = 0.5 // Where the frame mirrors best, as a share of its width, and how well, up to 1.
        var symmetry = 0.0
        var mirrorLine: Double? // The level line a reflection mirrors about, as a share of the frame's height.
        var ring: SceneLayout.Ring?
        var opening: CGRect? // As shares of the frame, from its top-left corner.
    }

    // slope is how many rows a level line drops per column, from the phone's tilt. Nil skips the horizon,
    // the meeting point and the mirror line, which only mean something while the phone is held upright.
    static func read(_ grid: SceneGrid, slope: Double?) -> Reading {
        let w = grid.width, h = grid.height
        // How sharply brightness changes at each cell, across and down (Sobel), and the size of that change.
        var across = [Double](repeating: 0, count: w * h), down = across, edges = across
        let luma = grid.luma
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let left = luma[i - w - 1] + 2 * luma[i - 1] + luma[i + w - 1]
                let right = luma[i - w + 1] + 2 * luma[i + 1] + luma[i + w + 1]
                let top = luma[i - w - 1] + 2 * luma[i - w] + luma[i - w + 1]
                let bottom = luma[i + w - 1] + 2 * luma[i + w] + luma[i + w + 1]
                across[i] = right - left
                down[i] = bottom - top
                edges[i] = (across[i] * across[i] + down[i] * down[i]).squareRoot()
            }
        }
        var reading = Reading()
        (reading.axis, reading.symmetry) = symmetry(edges, width: w, height: h)
        reading.ring = ring(across: across, down: down, edges: edges, width: w, height: h)
        reading.opening = opening(grid)
        if let slope {
            reading.horizon = horizon(grid, edges: edges, slope: slope)
            reading.meetingPoint = meetingPoint(across: across, down: down, edges: edges, width: w, height: h)
            // A waterline only runs along the rows while the phone is close to level.
            if abs(slope) < 0.1 { reading.mirrorLine = mirrorLine(grid) }
        }
        return reading
    }

    // The value below which this share of the values fall.
    private static func percentile(_ values: [Double], _ share: Double) -> Double {
        let sorted = values.sorted()
        let position = share * Double(sorted.count - 1)
        let lower = Int(position)
        return sorted[lower] + (sorted[min(lower + 1, sorted.count - 1)] - sorted[lower]) * (position - Double(lower))
    }

    // The horizon is the line where the frame's rows change the most, the same way across nearly the whole
    // width, with open sky above: smoother than what's below, and brighter or blue. A table edge or a
    // wall's foot can pass for one, and putting those on a composition line is no worse a choice.
    private static func horizon(_ grid: SceneGrid, edges: [Double], slope: Double) -> Double? {
        let w = grid.width, h = grid.height, count = h - 3
        // For each boundary between rows, how brightness and the two colors step from the two rows above
        // it to the two below. Color counts for more, since sky meets land in color before brightness.
        var steps = [[Double]](repeating: [Double](repeating: 0, count: count * w), count: 3)
        let planes = [grid.luma, grid.blue, grid.red], weights = [1.0, 1.5, 1.5]
        for plane in 0..<3 {
            let cells = planes[plane]
            for i in 0..<count {
                for x in 0..<w {
                    let above = cells[i * w + x] + cells[(i + 1) * w + x]
                    let below = cells[(i + 2) * w + x] + cells[(i + 3) * w + x]
                    steps[plane][i * w + x] = weights[plane] * (below - above) / 2
                }
            }
        }
        // Running totals down the rows of roughness, brightness, and blueness, for the sky check.
        var roughness = [Double](repeating: 0, count: h + 1), brightness = roughness, blueness = roughness
        for y in 0..<h {
            var rough = 0.0, light = 0.0, blue = 0.0
            for x in 0..<w {
                if x > 0, x < w - 1 { rough += edges[y * w + x] }
                light += grid.luma[y * w + x]
                blue += grid.blue[y * w + x] - grid.red[y * w + x]
            }
            roughness[y + 1] = roughness[y] + rough / Double(w - 2)
            brightness[y + 1] = brightness[y] + light / Double(w)
            blueness[y + 1] = blueness[y] + blue / Double(w)
        }
        func mean(_ totals: [Double], from: Int, to: Int) -> Double { (totals[to] - totals[from]) / Double(to - from) }

        var best: (score: Double, y: Double)?
        var step = [[Double]](repeating: [Double](repeating: 0, count: w), count: 3)
        for i in 0..<count {
            let row = i + 2, y = Double(row) / Double(h)
            guard y >= 0.08, y <= 0.93 else { continue }
            // The steps along a line through this row, tilted the way a level line is.
            var sums = [0.0, 0.0, 0.0], isInside = true
            for x in 0..<w {
                let line = Int((Double(i) + slope * (Double(x) - Double(w - 1) / 2)).rounded())
                guard line >= 0, line < count else { isInside = false; break }
                for plane in 0..<3 {
                    step[plane][x] = steps[plane][line * w + x]
                    sums[plane] += step[plane][x]
                }
            }
            guard isInside else { continue }
            let common = sums.map { $0 / Double(w) }
            let strength = (common[0] * common[0] + common[1] * common[1] + common[2] * common[2]).squareRoot()
            guard strength >= 18 else { continue }
            // The share of columns that step the common way by at least half as much.
            var agreeing = 0
            for x in 0..<w {
                let along = (step[0][x] * common[0] + step[1][x] * common[1] + step[2][x] * common[2]) / strength
                if along >= 0.5 * strength { agreeing += 1 }
            }
            let coverage = Double(agreeing) / Double(w)
            // A faint line has to cross the whole width; a strong one may be broken by something in front.
            guard coverage >= 0.95 || (strength >= 30 && coverage >= 0.8) else { continue }
            let roughAbove = mean(roughness, from: 1, to: row - 2), roughBelow = mean(roughness, from: row + 2, to: h - 1)
            let lightAbove = mean(brightness, from: 0, to: row - 1), lightBelow = mean(brightness, from: row + 1, to: h)
            let blueAbove = mean(blueness, from: 0, to: row - 1)
            guard roughAbove <= 70, roughAbove < 0.9 * roughBelow, lightAbove > lightBelow || blueAbove >= 15 else { continue }
            let score = strength * coverage
            if score > best?.score ?? 0 { best = (score, y) }
        }
        return best?.y
    }

    // How alike the two sides of the frame are about an upright line, tried at lines across the middle
    // 30% of the width. Edges are compared, softened, so shapes count for more than lighting, and each
    // row's average is taken out, so only what varies across a row counts. A frame without enough
    // detail to compare scores 0.
    private static func symmetry(_ edges: [Double], width w: Int, height h: Int) -> (axis: Double, score: Double) {
        var detail = [Double](repeating: 0, count: w * h)
        var total = 0.0
        for y in 0..<h {
            var rowTotal = 0.0
            for x in 0..<w {
                var sum = 0.0
                for dy in -1...1 {
                    for dx in -1...1 { sum += edges[min(max(y + dy, 0), h - 1) * w + min(max(x + dx, 0), w - 1)] }
                }
                detail[y * w + x] = sum / 9
                rowTotal += sum / 9
            }
            for x in 0..<w {
                detail[y * w + x] -= rowTotal / Double(w)
                total += abs(detail[y * w + x])
            }
        }
        guard total / Double(w * h) >= 20 else { return (0.5, 0) }
        var best = (axis: 0.5, score: 0.0)
        // Lines at whole and half columns: twice the line's position runs from 70% to 130% of the width.
        for twice in Int(0.7 * Double(w))...Int(1.3 * Double(w)) {
            let reach = min(twice / 2, w - (twice + 1) / 2)
            var both = 0.0, leftOnly = 0.0, rightOnly = 0.0
            for y in 0..<h {
                for k in 0..<reach {
                    let left = detail[y * w + twice / 2 - 1 - k], right = detail[y * w + (twice + 1) / 2 + k]
                    both += left * right
                    leftOnly += left * left
                    rightOnly += right * right
                }
            }
            let scale = (leftOnly * rightOnly).squareRoot()
            guard scale >= 1e-6 else { continue }
            if both / scale > best.score { best = (Double(twice) / 2 / Double(w), both / scale) }
        }
        return best
    }

    private struct Edge {
        let x: Double, y: Double // The cell's middle, in cells.
        let dx: Double, dy: Double // The direction the edge runs, one cell long.
        let weight: Double
        let direction: Int // Which sixth of a half turn it runs in.
    }

    // Leading lines, like rails or the two sides of a pier, are slanted edges that run to one point.
    // Each strong slanted edge votes along its own line; the busiest spot, counted without its single
    // commonest direction so one long edge can't make it, is refined to the point nearest all the
    // lines passing it. It counts only when those lines are a good share of the frame's slanted edges,
    // arrive from both sides in at least two directions, and meet in the upper two thirds of the frame.
    private static func meetingPoint(across: [Double], down: [Double], edges: [Double], width w: Int, height h: Int) -> CGPoint? {
        // Strong means in the top fifth of the frame, and never less than 60.
        let threshold = max(60, percentile(edges, 0.8))
        var slanted: [Edge] = []
        for y in 0..<h {
            for x in 0..<w where edges[y * w + x] >= threshold {
                // The edge runs across the direction brightness changes in.
                let dx = -down[y * w + x], dy = across[y * w + x]
                var angle = atan2(dy, dx) * 180 / .pi
                if angle < 0 { angle += 180 }
                if angle >= 180 { angle -= 180 }
                // Level and upright edges meet outside the frame, if anywhere.
                guard min(angle, 180 - angle) >= 12, abs(angle - 90) >= 12 else { continue }
                let length = (dx * dx + dy * dy).squareRoot()
                slanted.append(Edge(x: Double(x) + 0.5, y: Double(y) + 0.5, dx: dx / length, dy: dy / length,
                                    weight: min(edges[y * w + x], 3 * threshold) / threshold, direction: min(5, Int(angle / 30))))
            }
        }
        guard slanted.count >= 60 else { return nil }

        // Votes on a grid a third as fine, a layer per direction. An edge skips its own surroundings,
        // so a patch of texture can't vote for itself.
        let votesWide = w / 3, votesHigh = h / 3
        var votes = [Double](repeating: 0, count: 6 * votesWide * votesHigh)
        var lastVoter = [Int](repeating: -1, count: votesWide * votesHigh)
        for (index, edge) in slanted.enumerated() {
            for sign in [1.0, -1.0] {
                var distance = 12.0
                while true {
                    let x = edge.x + sign * edge.dx * distance, y = edge.y + sign * edge.dy * distance
                    guard x >= 0, y >= 0, x < Double(w), y < Double(h) else { break }
                    let cell = Int(y * Double(votesHigh) / Double(h)) * votesWide + Int(x * Double(votesWide) / Double(w))
                    if lastVoter[cell] != index {
                        lastVoter[cell] = index
                        votes[edge.direction * votesWide * votesHigh + cell] += edge.weight
                    }
                    distance += 1.5
                }
            }
        }
        // Each spot takes in its neighbors, so near misses add up.
        var peak = (score: -1.0, x: 0, y: 0)
        for y in 0..<votesHigh {
            for x in 0..<votesWide {
                var all = 0.0, commonest = 0.0
                for direction in 0..<6 {
                    var sum = 0.0
                    for dy in -1...1 {
                        for dx in -1...1 where y + dy >= 0 && y + dy < votesHigh && x + dx >= 0 && x + dx < votesWide {
                            sum += votes[direction * votesWide * votesHigh + (y + dy) * votesWide + x + dx]
                        }
                    }
                    all += sum
                    commonest = max(commonest, sum)
                }
                if all - commonest > peak.score { peak = (all - commonest, x, y) }
            }
        }
        var x = (Double(peak.x) + 0.5) * Double(w) / Double(votesWide), y = (Double(peak.y) + 0.5) * Double(h) / Double(votesHigh)

        // The edges whose lines pass within reach of the point, from at least ten cells away.
        func passing(within reach: Double) -> [Edge] {
            slanted.filter { edge in
                let miss = abs((x - edge.x) * edge.dy - (y - edge.y) * edge.dx)
                let away = ((x - edge.x) * (x - edge.x) + (y - edge.y) * (y - edge.y)).squareRoot()
                return miss < reach && away >= 10
            }
        }
        for reach in [6.0, 4.0, 3.0] {
            let lines = passing(within: reach)
            guard lines.count >= 20 else { return nil }
            // Least squares: the point with the smallest weighted distances to the lines.
            var a11 = 0.0, a12 = 0.0, a22 = 0.0, b1 = 0.0, b2 = 0.0
            for edge in lines {
                let nx = edge.dy, ny = -edge.dx, offset = nx * edge.x + ny * edge.y
                a11 += edge.weight * nx * nx
                a12 += edge.weight * nx * ny
                a22 += edge.weight * ny * ny
                b1 += edge.weight * offset * nx
                b2 += edge.weight * offset * ny
            }
            let determinant = a11 * a22 - a12 * a12
            guard abs(determinant) >= 1e-6 else { return nil }
            (x, y) = ((b1 * a22 - b2 * a12) / determinant, (a11 * b2 - a12 * b1) / determinant)
        }
        let lines = passing(within: 3)
        let weight = lines.reduce(0) { $0 + $1.weight }
        var distant = 0.0
        for edge in slanted where ((x - edge.x) * (x - edge.x) + (y - edge.y) * (y - edge.y)).squareRoot() >= 10 {
            distant += edge.weight
        }
        guard lines.count >= 90, weight >= 0.3 * distant else { return nil }
        var directions = [Double](repeating: 0, count: 6)
        for edge in lines { directions[edge.direction] += edge.weight }
        guard directions.sorted()[4] >= 0.2 * weight else { return nil }
        let fromLeft = lines.reduce(0) { $0 + ($1.x < x ? $1.weight : 0) } / weight
        guard fromLeft >= 0.25, fromLeft <= 0.75 else { return nil }
        // Lines along the ground run to the horizon, which sits around the middle of a frame held upright.
        // Edges that meet low in the frame, like a laptop's sides seen from above, lead nowhere.
        guard x >= 0.05 * Double(w), x <= 0.95 * Double(w), y >= 0.05 * Double(h), y <= 0.69 * Double(h) else { return nil }
        return CGPoint(x: x / Double(w), y: y / Double(h))
    }

    // A reflection mirrors the scene about a level line, the waterline. Brightness and color are
    // compared above and below each candidate line, on a grid half as fine so ripples matter less, and
    // with whatever is the same along a whole row or column taken out, so only shapes count. Only a
    // clean mirror passes: most reflections are too blurred or broken to tell apart from chance, and a
    // subject that's alike top and bottom, like a cup seen from above, passes too.
    private static func mirrorLine(_ grid: SceneGrid) -> Double? {
        let w = grid.width / 2, h = grid.height / 2
        var shapes: [[Double]] = []
        var detail = 0.0
        for (plane, weight) in [(grid.luma, 1.0), (grid.blue, 1.5), (grid.red, 1.5)] {
            var cells = [Double](repeating: 0, count: w * h)
            var rows = [Double](repeating: 0, count: h), columns = [Double](repeating: 0, count: w), all = 0.0
            for y in 0..<h {
                for x in 0..<w {
                    let i = 2 * y * grid.width + 2 * x
                    let value = weight * (plane[i] + plane[i + 1] + plane[i + grid.width] + plane[i + grid.width + 1]) / 4
                    cells[y * w + x] = value
                    rows[y] += value / Double(w)
                    columns[x] += value / Double(h)
                    all += value / Double(w * h)
                }
            }
            var size = 0.0
            for y in 0..<h {
                for x in 0..<w {
                    cells[y * w + x] += all - rows[y] - columns[x]
                    size += abs(cells[y * w + x])
                }
            }
            detail += size / Double(w * h) / 3
            shapes.append(cells)
        }
        guard detail >= 8 else { return nil }
        var best = (score: 0.0, line: 0.5)
        // Lines at whole and half rows: twice the line's position runs from 60% to 140% of the height.
        for twice in Int(0.6 * Double(h))...Int(1.4 * Double(h)) {
            let reach = min(twice / 2, h - (twice + 1) / 2)
            // The row either side of the line is skipped: a line always looks like itself.
            guard Double(reach - 1) >= Double(h) * 0.22 else { continue }
            var both = 0.0, aboveOnly = 0.0, belowOnly = 0.0
            for cells in shapes {
                for k in 0..<(reach - 1) {
                    let above = (twice / 2 - 2 - k) * w, below = ((twice + 1) / 2 + 1 + k) * w
                    for x in 0..<w {
                        both += cells[above + x] * cells[below + x]
                        aboveOnly += cells[above + x] * cells[above + x]
                        belowOnly += cells[below + x] * cells[below + x]
                    }
                }
            }
            let scale = (aboveOnly * belowOnly).squareRoot()
            guard scale >= 1e-6 else { continue }
            if both / scale > best.score { best = (both / scale, Double(twice) / 2 / Double(h)) }
        }
        return best.score >= 0.65 && best.line >= 0.35 && best.line <= 0.65 ? best.line : nil
    }

    // A ring is a circle that shows nearly all the way round, like a wheel, a round window, or a cup
    // seen from above. Every strong edge votes for the middles of the circles it could lie on, which
    // are along the direction brightness changes in. Around the busiest spot, the radius is taken
    // whose edges, facing that middle, cover the most of the circle. It counts when they cover at
    // least 22 of 24 equal slices with 140 cells or more, at a radius of 18% of the short side or
    // more, inside the frame.
    private static func ring(across: [Double], down: [Double], edges: [Double], width w: Int, height h: Int) -> SceneLayout.Ring? {
        let short = min(w, h)
        let threshold = max(60, percentile(edges, 0.8))
        var xs: [Double] = [], ys: [Double] = [], ux: [Double] = [], uy: [Double] = []
        for y in 0..<h {
            for x in 0..<w where edges[y * w + x] >= threshold {
                xs.append(Double(x))
                ys.append(Double(y))
                ux.append(across[y * w + x] / edges[y * w + x])
                uy.append(down[y * w + x] / edges[y * w + x])
            }
        }
        guard xs.count >= 60 else { return nil }
        let radii = Int(0.14 * Double(short))...Int(0.5 * Double(short))
        var votes = [Double](repeating: 0, count: w * h)
        for radius in radii {
            for sign in [1.0, -1.0] {
                for i in xs.indices {
                    let x = Int((xs[i] + sign * Double(radius) * ux[i] + 0.5).rounded(.down))
                    let y = Int((ys[i] + sign * Double(radius) * uy[i] + 0.5).rounded(.down))
                    if x >= 0, x < w, y >= 0, y < h { votes[y * w + x] += 1 }
                }
            }
        }
        // Each spot takes in its neighbors, so near misses add up.
        var peak = (votes: -1.0, x: 0, y: 0)
        for y in 0..<h {
            for x in 0..<w {
                var sum = 0.0
                for dy in -1...1 {
                    for dx in -1...1 where y + dy >= 0 && y + dy < h && x + dx >= 0 && x + dx < w { sum += votes[(y + dy) * w + x + dx] }
                }
                if sum > peak.votes { peak = (sum, x, y) }
            }
        }
        var best: (covered: Int, count: Int, x: Double, y: Double, radius: Double)?
        for y in max(peak.y - 1, 0)...min(peak.y + 1, h - 1) {
            for x in max(peak.x - 1, 0)...min(peak.x + 1, w - 1) {
                // The edges that face this middle: how far out each is, and which slice of the circle it's in.
                var distances: [Double] = [], slices: [UInt32] = []
                for i in xs.indices {
                    let dx = xs[i] - Double(x), dy = ys[i] - Double(y)
                    let distance = (dx * dx + dy * dy).squareRoot()
                    guard abs(dx * ux[i] + dy * uy[i]) / max(distance, 1e-6) >= 0.9 else { continue }
                    distances.append(distance)
                    slices.append(1 << UInt32(min(Int((atan2(dy, dx) + .pi) / (2 * .pi) * 24), 23)))
                }
                for radius in radii {
                    var covered: UInt32 = 0, count = 0
                    for i in distances.indices where abs(distances[i] - Double(radius)) <= 1.5 {
                        covered |= slices[i]
                        count += 1
                    }
                    if best == nil || (covered.nonzeroBitCount, count) > (best!.covered, best!.count) {
                        best = (covered.nonzeroBitCount, count, Double(x) + 0.5, Double(y) + 0.5, Double(radius))
                    }
                }
            }
        }
        guard let best, best.covered >= 22, best.count >= 140, best.radius >= 0.18 * Double(short) else { return nil }
        guard best.x - best.radius >= -0.05 * Double(w), best.x + best.radius <= 1.05 * Double(w),
              best.y - best.radius >= -0.05 * Double(h), best.y + best.radius <= 1.05 * Double(h) else { return nil }
        return SceneLayout.Ring(center: CGPoint(x: best.x / Double(w), y: best.y / Double(h)), radius: CGFloat(best.radius / Double(w)))
    }

    // An opening is a bright view with a dark surround on at least three sides of the frame, like the
    // view through a window, a doorway, or a gap between trees. The frame is split into bright and
    // dark halfway between its darker and brighter fifths, and the opening is the largest bright patch:
    // between 8% and 65% of the frame, and reaching no more than one of its edges. A bright thing on a
    // dark background passes too, which is why the guide only places an opening when there's no subject.
    private static func opening(_ grid: SceneGrid) -> CGRect? {
        let w = grid.width, h = grid.height, short = min(w, h)
        let low = percentile(grid.luma, 0.2), high = percentile(grid.luma, 0.8)
        guard high - low >= 60 else { return nil }
        let bright = grid.luma.map { $0 >= (low + high) / 2 }
        // How bright each edge of the frame is, in a band 8% of the short side deep.
        let band = max(2, Int(0.08 * Double(short) + 0.5))
        var darkSides = 0
        for side in 0..<4 {
            var lit = 0, total = 0
            for y in 0..<h {
                for x in 0..<w {
                    let isInBand = side == 0 ? y < band : side == 1 ? y >= h - band : side == 2 ? x < band : x >= w - band
                    guard isInBand else { continue }
                    total += 1
                    if bright[y * w + x] { lit += 1 }
                }
            }
            if Double(lit) <= 0.25 * Double(total) { darkSides += 1 }
        }
        guard darkSides >= 3 else { return nil }

        // The bright cells reached from a cell through cells of mask.
        func patch(through mask: [Bool], from start: Int, seen: inout [Bool]) -> [Int] {
            var stack = [start], cells: [Int] = []
            seen[start] = true
            while let cell = stack.popLast() {
                if bright[cell] { cells.append(cell) }
                let x = cell % w, y = cell / w
                for (nx, ny) in [(x, y + 1), (x, y - 1), (x + 1, y), (x - 1, y)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
                    let next = ny * w + nx
                    if mask[next], !seen[next] {
                        seen[next] = true
                        stack.append(next)
                    }
                }
            }
            return cells
        }
        // A patch's bounds, and how many of the frame's edges they reach.
        func bounds(_ cells: [Int]) -> (left: Int, right: Int, top: Int, bottom: Int, edges: Int) {
            var left = w, right = 0, top = h, bottom = 0
            for cell in cells {
                left = min(left, cell % w)
                right = max(right, cell % w + 1)
                top = min(top, cell / w)
                bottom = max(bottom, cell / w + 1)
            }
            let edges = [left <= 1, right >= w - 1, top <= 1, bottom >= h - 1].filter { $0 }.count
            return (left, right, top, bottom, edges)
        }

        var seen = [Bool](repeating: false, count: w * h)
        var largest: (start: Int, cells: [Int])?
        for cell in 0..<(w * h) where bright[cell] && !seen[cell] {
            let cells = patch(through: bright, from: cell, seen: &seen)
            if cells.count > largest?.cells.count ?? 0 { largest = (cell, cells) }
        }
        guard let largest else { return nil }
        var box = bounds(largest.cells)
        let share = Double(largest.cells.count) / Double(w * h)
        guard box.edges <= 1, share >= 0.08, share <= 0.65 else { return nil }
        // The bars across a window are a cell or two wide. Growing the bright cells by two joins its
        // panes, and the joined patch is the opening unless it reaches more of the frame's edges.
        var grown = bright
        for _ in 0..<2 {
            let before = grown
            for y in 0..<h {
                for x in 0..<w where !before[y * w + x] {
                    let touches = (y > 0 && before[(y - 1) * w + x]) || (y < h - 1 && before[(y + 1) * w + x])
                        || (x > 0 && before[y * w + x - 1]) || (x < w - 1 && before[y * w + x + 1])
                    if touches { grown[y * w + x] = true }
                }
            }
        }
        var fresh = [Bool](repeating: false, count: w * h)
        let joined = bounds(patch(through: grown, from: largest.start, seen: &fresh))
        if joined.edges <= 1 { box = joined }
        return CGRect(x: Double(box.left) / Double(w), y: Double(box.top) / Double(h),
                      width: Double(box.right - box.left) / Double(w), height: Double(box.bottom - box.top) / Double(h))
    }
}
