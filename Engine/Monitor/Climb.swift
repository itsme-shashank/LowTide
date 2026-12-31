import Foundation

/// An app that keeps using more and more memory without giving it back, which often means a memory leak.
nonisolated struct Climb: Sendable, Equatable {
    let from: Int64
    let to: Int64
    let since: Date

    static let shortest = 4.0 * 3600

    /// Looks for a steady climb in an app's memory since it was opened.
    ///
    /// All of these have to be true, so ordinary ups and downs don't raise an alarm: at least 4 hours of
    /// readings, at least half a gigabyte and half as much again on top, mostly rising, and still rising now.
    static func find(_ points: [MemoryPoint], opened: Date? = nil) -> Climb? {
        // The first minutes after opening always go up.
        let start = opened.map { $0.addingTimeInterval(15 * 60) } ?? .distantPast
        let points = sinceLastRestart(points.filter { $0.date >= start })
        guard points.count >= 8, let first = points.first, let last = points.last, last.date.timeIntervalSince(first.date) >= shortest else { return nil }

        // Work with 12 equal parts, so a long night of readings doesn't outweigh the rest.
        let size = Double(points.count) / 12
        let parts: [Double] = (0..<12).compactMap { part in
            let slice = points[Int(Double(part) * size)..<max(Int(Double(part) * size) + 1, min(points.count, Int(Double(part + 1) * size)))].map { Double($0.bytes) }.sorted()
            return slice.isEmpty ? nil : slice[slice.count / 2]
        }
        guard let low = parts.first, let high = parts.last, high - low >= 500_000_000, high >= low * 1.5 else { return nil }

        // How many pairs of parts go up, from -1 (always down) to 1 (always up).
        var up = 0, pairs = 0
        for i in parts.indices { for j in parts.indices where j > i { up += parts[j] > parts[i] ? 1 : parts[j] < parts[i] ? -1 : 0; pairs += 1 } }
        guard Double(up) / Double(pairs) >= 0.7 else { return nil }
        // One big jump that then stays level isn't a leak.
        let largestStep = zip(parts, parts.dropFirst()).map { $1 - $0 }.max() ?? 0
        guard largestStep < (high - low) * 0.6, high > parts[8] * 1.02 else { return nil }
        return Climb(from: Int64(low), to: last.bytes, since: first.date)
    }

    /// Drops everything before the app was last closed or gave most of its memory back.
    private static func sinceLastRestart(_ points: [MemoryPoint]) -> [MemoryPoint] {
        guard points.count > 1 else { return points }
        var start = 0, peak = points[0].bytes
        for i in points.indices.dropFirst() {
            if Double(points[i].bytes) < Double(peak) * 0.45 {
                start = i
                peak = points[i].bytes
            } else {
                peak = max(peak, points[i].bytes)
            }
        }
        return Array(points[start...])
    }
}
