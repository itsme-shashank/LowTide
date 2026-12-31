import Foundation

/// One thing worth doing, for the top of the Overview.
nonisolated struct Advice: Identifiable, Sendable, Equatable {
    enum Place: Sendable, Equatable { case cleanup(String), developer(String), performance, unusedApps, largeFiles, access }

    let id: String
    let symbol: String
    let hue: Hue
    let title: String
    let detail: String
    let bytes: Int64
    let place: Place

    static let most = 3

    /// What to do first: things that are wrong now, then what frees the most without any risk.
    static func list(groups: [JunkGroup], running: [RunningApp], climbs: [String: Climb], unused: [InstalledApp], files: [BigFile], space: DiskSpace?, hasFullAccess: Bool, now: Date = .now) -> [Advice] {
        var urgent: [Advice] = [], safe: [Advice] = [], look: [Advice] = []

        for app in running {
            guard let climb = climbs[app.id] else { continue }
            let hours = Int(now.timeIntervalSince(climb.since) / 3600)
            urgent.append(Advice(id: "climb/" + app.id, symbol: "memorychip.fill", hue: .coral, title: "\(app.name) keeps using more memory",
                                 detail: "\(climb.from.memoryText) \(hours < 48 ? "\(hours) hours" : "\(hours / 24) days") ago, \(app.memory.memoryText) now. Quitting and reopening it helps.", bytes: app.memory, place: .performance))
        }
        for group in groups where group.isSuggested && group.tickedBytes >= 200_000_000 {
            let ticked = group.items.filter(\.isOn), names = ticked.prefix(2).map(\.name)
            let detail = "\(ticked.count > 2 ? names.joined(separator: ", ") + " and more" : names.joined(separator: " and ")). \(group.after)"
            safe.append(Advice(id: "group/" + group.id, symbol: group.symbol, hue: group.hue, title: group.name, detail: detail, bytes: group.tickedBytes, place: isDeveloper(group) ? .developer(group.id) : .cleanup(group.id)))
        }
        let unusedBytes = unused.reduce(0) { $0 + $1.bytes }
        if unusedBytes >= 500_000_000 {
            look.append(Advice(id: "unused", symbol: "square.grid.2x2", hue: .rose, title: unused.count == 1 ? "An app you don't use" : "\(unused.count) apps you don't use",
                               detail: "\(unused.sorted { $0.bytes > $1.bytes }.prefix(3).map(\.name).joined(separator: ", ")). Not opened for 6 months.", bytes: unusedBytes, place: .unusedApps))
        }
        let old = files.filter { $0.daysAgo(now) >= 365 }, oldBytes = old.reduce(0) { $0 + $1.frees }
        if oldBytes >= 1_000_000_000 {
            look.append(Advice(id: "old", symbol: "clock.badge.exclamationmark", hue: .amber, title: "Large files from long ago", detail: "\(count(old.count, "file")) you haven't opened for a year.", bytes: oldBytes, place: .largeFiles))
        }
        for group in groups where !group.isSuggested && group.safety != .goneForGood && group.bytes >= 1_000_000_000 {
            look.append(Advice(id: "group/" + group.id, symbol: group.symbol, hue: group.hue, title: group.name, detail: "\(group.items.prefix(2).map(\.name).joined(separator: " and ")). Have a look first.", bytes: group.bytes, place: isDeveloper(group) ? .developer(group.id) : .cleanup(group.id)))
        }
        if !hasFullAccess {
            look.append(Advice(id: "access", symbol: "eye.slash.fill", hue: .stone, title: "LowTide can't see everything yet", detail: "Mail, Photos and data inside apps are hidden until you allow it.", bytes: 0, place: .access))
        }
        let bySize = { (a: Advice, b: Advice) in a.bytes > b.bytes }
        return Array((urgent.sorted(by: bySize) + safe.sorted(by: bySize) + look.sorted(by: bySize)).prefix(most))
    }

    private static func isDeveloper(_ group: JunkGroup) -> Bool { ["xcode", "android", "packages", "models", "docker", "simulators", "projects", "agents"].contains(group.id) }
}
