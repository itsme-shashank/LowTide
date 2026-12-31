import CoreGraphics
import Foundation

/// Splits a shape into pieces whose areas match the given sizes, with natural edges instead of straight rows.
///
/// This is a Voronoi treemap: every piece claims the space nearest to it, and pieces that are
/// too small or too big are adjusted until each area is within 1% of its size.
nonisolated enum PebbleLayout {
    /// Each size as a share of the whole. Tiny ones get a minimum, so they stay big enough to see.
    static func shares(_ sizes: [Double]) -> [Double] {
        let total = max(sizes.reduce(0, +), 0.0001)
        let raised = sizes.map { max($0 / total, 0.005) }
        let sum = raised.reduce(0, +)
        return raised.map { $0 / sum }
    }

    /// `sizes` must be sorted largest first. `container` must be convex.
    static func split(_ sizes: [Double], in container: [CGPoint]) -> [[CGPoint]] {
        guard sizes.count > 1 else { return sizes.isEmpty ? [] : [container] }
        let whole = area(container)
        let total = sizes.reduce(0, +)
        guard total > 0, whole > 1 else { return sizes.map { _ in [] } }
        let targets = shares(sizes).map { $0 * whole }

        // Start from the plain treemap, pulled in a little so every piece begins inside the shape.
        let middle = centre(container)
        var sites = Treemap.layout(sizes, in: bounds(container)).map {
            CGPoint(x: middle.x + ($0.midX - middle.x) * 0.8, y: middle.y + ($0.midY - middle.y) * 0.8)
        }
        var weights = [Double](repeating: whole / Double(sizes.count) / 2, count: sizes.count)
        var cells = claim(sites, weights, container)

        // First find good positions: move each piece to the middle of its space and nudge its weight.
        var best = (error: Double.infinity, sites: sites, weights: weights)
        for _ in 0..<40 {
            for i in sites.indices where cells[i].count > 2 { sites[i] = centre(cells[i]) }
            calm(&weights, sites)
            cells = claim(sites, weights, container)
            let error = sites.indices.reduce(0) { $0 + abs(targets[$1] - area(cells[$1])) / targets[$1] }
            if error < best.error { best = (error, sites, weights) }
            for i in sites.indices {
                let current = max(area(cells[i]), whole * 0.0005)
                weights[i] = max(weights[i] * min(max(targets[i] / current, 0.5), 2), 1)
            }
            calm(&weights, sites)
            cells = claim(sites, weights, container)
        }

        // Then keep the best positions and solve for the areas. How fast an area changes with its
        // weight depends on how long its borders are and how far away its neighbours sit.
        sites = best.sites
        weights = best.weights
        cells = claim(sites, weights, container)
        for _ in 0..<200 {
            let missing = sites.indices.map { targets[$0] - area(cells[$0]) }
            if zip(missing, targets).allSatisfy({ abs($0) / $1 < 0.01 }) { break }
            let before = weights
            for i in sites.indices {
                let others = sites.indices.filter { $0 != i }
                let nearest = pow(others.map { distance(sites[i], sites[$0]) }.min() ?? 1, 2)
                if cells[i].isEmpty {
                    // Give a squeezed-out piece just enough weight to hold its own position again.
                    weights[i] = (others.map { before[$0] - pow(distance(sites[i], sites[$0]), 2) }.max() ?? 0) + nearest * 0.1
                } else {
                    let step = missing[i] / max(borderGive(i, sites, before, cells[i]), 0.0001) * 0.6
                    weights[i] += min(max(step, -nearest * 0.25), nearest * 0.25)
                }
            }
            cells = claim(sites, weights, container)
        }
        return cells
    }

    /// Stops a heavy piece from swallowing a light neighbour's position.
    private static func calm(_ weights: inout [Double], _ sites: [CGPoint]) {
        for _ in 0..<8 {
            var changed = false
            for i in sites.indices {
                for j in sites.indices where j != i && weights[i] > weights[j] {
                    let gap = pow(distance(sites[i], sites[j]), 2)
                    if gap < weights[i] - weights[j] {
                        weights[i] = gap + weights[j] / 2
                        changed = true
                    }
                }
            }
            if !changed { return }
        }
    }

    /// How much a piece's area changes when its weight goes up by one.
    private static func borderGive(_ i: Int, _ sites: [CGPoint], _ weights: [Double], _ cell: [CGPoint]) -> Double {
        var sum = 0.0
        for j in sites.indices where j != i {
            let apart = max(distance(sites[i], sites[j]), 0.0001)
            let a = CGPoint(x: (sites[j].x - sites[i].x) / apart, y: (sites[j].y - sites[i].y) / apart)
            // Where the shared border crosses the line between the two pieces.
            let border = (apart * apart + weights[i] - weights[j]) / (2 * apart)
            for k in cell.indices {
                let p = cell[k], q = cell[(k + 1) % cell.count]
                let onP = (p.x - sites[i].x) * a.x + (p.y - sites[i].y) * a.y - border
                let onQ = (q.x - sites[i].x) * a.x + (q.y - sites[i].y) * a.y - border
                if abs(onP) < 0.01 && abs(onQ) < 0.01 { sum += distance(p, q) / (2 * apart) }
            }
        }
        return sum
    }

    /// Gives each site the part of the container that is nearest to it, taking its weight into account.
    private static func claim(_ sites: [CGPoint], _ weights: [Double], _ container: [CGPoint]) -> [[CGPoint]] {
        sites.indices.map { i in
            var cell = container
            for j in sites.indices where j != i && !cell.isEmpty {
                let a = CGPoint(x: 2 * (sites[j].x - sites[i].x), y: 2 * (sites[j].y - sites[i].y))
                let b = sites[j].x * sites[j].x + sites[j].y * sites[j].y - sites[i].x * sites[i].x - sites[i].y * sites[i].y + weights[i] - weights[j]
                cell = clip(cell, a, b)
            }
            return cell
        }
    }

    /// Keeps the part of a convex shape where a·p <= b.
    private static func clip(_ shape: [CGPoint], _ a: CGPoint, _ b: Double) -> [CGPoint] {
        var kept: [CGPoint] = []
        for index in shape.indices {
            let p = shape[index], q = shape[(index + 1) % shape.count]
            let dp = a.x * p.x + a.y * p.y - b, dq = a.x * q.x + a.y * q.y - b
            if dp <= 0 { kept.append(p) }
            if (dp < 0 && dq > 0) || (dp > 0 && dq < 0) {
                let t = dp / (dp - dq)
                kept.append(CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t))
            }
        }
        return kept.count > 2 ? kept : []
    }

    // MARK: Geometry

    static func area(_ shape: [CGPoint]) -> Double {
        guard shape.count > 2 else { return 0 }
        var sum = 0.0
        for i in shape.indices {
            let p = shape[i], q = shape[(i + 1) % shape.count]
            sum += p.x * q.y - q.x * p.y
        }
        return abs(sum) / 2
    }

    static func centre(_ shape: [CGPoint]) -> CGPoint {
        var x = 0.0, y = 0.0, twiceArea = 0.0
        for i in shape.indices {
            let p = shape[i], q = shape[(i + 1) % shape.count]
            let cross = p.x * q.y - q.x * p.y
            x += (p.x + q.x) * cross
            y += (p.y + q.y) * cross
            twiceArea += cross
        }
        guard abs(twiceArea) > 0.0001 else { return shape.first ?? .zero }
        return CGPoint(x: x / (3 * twiceArea), y: y / (3 * twiceArea))
    }

    static func bounds(_ shape: [CGPoint]) -> CGRect {
        let xs = shape.map(\.x), ys = shape.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .zero }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private static func distance(_ p: CGPoint, _ q: CGPoint) -> Double { hypot(p.x - q.x, p.y - q.y) }

    /// A rectangle with softly curved sides, like a flat stone.
    static func softRectangle(_ rect: CGRect, points: Int = 72) -> [CGPoint] {
        (0..<points).map { step in
            let angle = Double(step) / Double(points) * 2 * .pi
            let c = cos(angle), s = sin(angle)
            return CGPoint(
                x: rect.midX + rect.width / 2 * (c < 0 ? -1 : 1) * pow(abs(c), 0.25),
                y: rect.midY + rect.height / 2 * (s < 0 ? -1 : 1) * pow(abs(s), 0.25)
            )
        }
    }
}

/// The outline of one piece: a centre, and how far the edge is in every direction.
/// Keeping the same number of directions for every piece lets any shape melt into any other.
nonisolated struct Pebble: Equatable, Sendable {
    static let directions = 72

    var centre: CGPoint
    var radii: [Double]

    /// Rounds the corners of a convex cell and leaves a gap around it.
    /// `roundness` runs from about 3 (very round) to 12 (nearly the original corners).
    init?(cell: [CGPoint], gap: Double, roundness: Double = 6) {
        guard cell.count > 2 else { return nil }
        let middle = PebbleLayout.centre(cell)
        // Each edge as the direction it faces and its distance from the centre.
        let edges: [(x: Double, y: Double, far: Double)] = cell.indices.compactMap { i in
            let p = cell[i], q = cell[(i + 1) % cell.count]
            let length = hypot(q.x - p.x, q.y - p.y)
            guard length > 0.01 else { return nil }
            var x = (q.y - p.y) / length, y = -(q.x - p.x) / length
            var far = (p.x - middle.x) * x + (p.y - middle.y) * y
            if far < 0 { (x, y, far) = (-x, -y, -far) }
            return (x, y, max(far - gap, 1.5))
        }
        guard edges.count > 2 else { return nil }
        centre = middle
        radii = (0..<Self.directions).map { step in
            let angle = Double(step) / Double(Self.directions) * 2 * .pi
            let c = cos(angle), s = sin(angle)
            let sum = edges.reduce(0.0) { $0 + pow(max(0, ($1.x * c + $1.y * s) / $1.far), roundness) }
            return sum > 0 ? pow(sum, -1 / roundness) : 1.5
        }
    }

    /// Distance to the farthest edge.
    var reach: Double { radii.max() ?? 0 }
    /// Distance to the nearest edge: the room there is for a label.
    var core: Double { radii.min() ?? 0 }

    /// The outline as points, shrunk towards the centre by `scale`.
    func points(scale: Double = 1) -> [CGPoint] {
        radii.enumerated().map { step, radius in
            let angle = Double(step) / Double(Self.directions) * 2 * .pi
            return CGPoint(x: centre.x + cos(angle) * radius * scale, y: centre.y + sin(angle) * radius * scale)
        }
    }
}
