import Foundation

nonisolated enum GrowthRange: Int, CaseIterable, Identifiable, Sendable {
    case month = 30, quarter = 90, year = 365
    var id: Self { self }
    var label: String {
        switch self {
        case .month: "30 days"
        case .quarter: "90 days"
        case .year: "1 year"
        }
    }
}

/// An area that got bigger or smaller.
nonisolated struct Grower: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let hue: Hue
    let bytes: Int64
    var change: Double { Double(bytes) / 1e9 }
}

/// How fast the disk fills up.
nonisolated struct Pace: Sendable, Equatable {
    /// Bytes a day. Zero or less means the disk isn't filling up.
    let perDay: Double

    var perMonth: Double { perDay * 30 }

    /// Fewer days than this say little about the pace.
    static let daysNeeded = 7

    /// Finds the pace from daily readings. Cleanups are added back first, so a big cleanup doesn't look like
    /// the disk stopped filling, and the middle of all slopes is used, so one large download doesn't count for much.
    init?(_ points: [UsedPoint], freed: [(date: Date, bytes: Int64)] = []) {
        guard let first = points.first, let last = points.last, last.date.timeIntervalSince(first.date) >= Double(Self.daysNeeded) * 86_400 * 0.95 else { return nil }
        let values = points.map { point in
            (day: point.date.timeIntervalSince(first.date) / 86_400, bytes: Double(point.bytes + freed.filter { $0.date > first.date && $0.date <= point.date }.reduce(0) { $0 + $1.bytes }))
        }
        var slopes: [Double] = []
        for i in values.indices { for j in values.indices where values[j].day - values[i].day >= 1 { slopes.append((values[j].bytes - values[i].bytes) / (values[j].day - values[i].day)) } }
        guard !slopes.isEmpty else { return nil }
        slopes.sort()
        let middle = slopes.count / 2
        perDay = slopes.count % 2 == 1 ? slopes[middle] : (slopes[middle - 1] + slopes[middle]) / 2
    }

    /// When the disk is full at this pace. Nil when that's more than three years away.
    func fullDate(free: Int64, from now: Date = .now) -> Date? {
        guard perDay > 0 else { return nil }
        let days = Double(free) / perDay
        return days <= 1095 ? now.addingTimeInterval(days * 86_400) : nil
    }
}

nonisolated enum Growth {
    enum Source: Equatable, Sendable {
        /// The difference between two days in LowTide's own record.
        case record(days: Int)
        /// Files that arrived in that time. Used until the record goes back far enough.
        case newFiles
    }

    struct Changes: Sendable, Equatable {
        var source = Source.newFiles
        var list: [Grower] = []
    }

    /// What changed in a range, biggest change first.
    static func changes(_ range: GrowthRange, now totals: [String: Totals], journal: Journal, at date: Date = .now) -> Changes {
        let past = journal.areas(daysAgo: range.rawValue, now: date)
        let changes = totals.mapValues { totals -> Int64 in
            switch range {
            case .month: totals.month
            case .quarter: totals.quarter
            case .year: totals.year
            }
        }
        var amounts = changes
        if let past {
            amounts = totals.mapValues(\.bytes)
            for id in Set(totals.keys).union(past.sizes.keys) { amounts[id] = (totals[id]?.bytes ?? 0) - (past.sizes[id] ?? 0) }
        }
        let list = amounts.compactMap { id, bytes -> Grower? in
            // Swap and system files come and go every hour, so they'd only add noise.
            guard id != "macos", abs(bytes) >= 50_000_000, let area = Area.named(id) else { return nil }
            return Grower(id: id, name: area.name, symbol: area.symbol, hue: area.hue, bytes: bytes)
        }
        return Changes(source: past.map { .record(days: $0.days) } ?? .newFiles, list: list.sorted { ($0.bytes < 0 ? 1 : 0, -abs($0.bytes)) < ($1.bytes < 0 ? 1 : 0, -abs($1.bytes)) })
    }
}
