import Foundation

/// What happens to something if you remove it. Shown on every item LowTide offers to clean.
nonisolated enum Safety: String, Sendable, Codable {
    case comesBack, canPutBack, staysInCloud, goneForGood, neverTouched
}

nonisolated enum CleanArea: Hashable, Sendable {
    case everyday, developer, everything
}

/// How an item is removed.
nonisolated enum Removal: Sendable, Equatable {
    /// Moved to the Trash, so it can be put back.
    case trash([Target])
    /// Removed straight away, because it can't wait in the Trash.
    case forGood([Target])
    /// The copy on this Mac goes, and the file stays in iCloud.
    case evict([Target])
    /// Another tool removes its own files.
    case command(Command)
    /// Photos moves them to its own Recently Deleted album.
    case photos([String])

    var targets: [Target] {
        switch self {
        case .trash(let targets), .forGood(let targets), .evict(let targets): targets
        case .command, .photos: []
        }
    }
}

nonisolated struct Command: Sendable, Equatable {
    var tool: String
    var arguments: [String]
}

nonisolated struct JunkItem: Identifiable, Sendable, Equatable {
    /// Stays the same from one scan to the next.
    let id: String
    let name: String
    let note: String
    var bytes: Int64
    var isOn = false
    /// Why it can't be chosen, if it can't.
    var lock: String?
    var removal: Removal
    /// For similar photos: every shot in the set, so the person can choose which to keep.
    var shots: [Shot] = []

    var isLocked: Bool { lock != nil }
    var gb: Double { Double(bytes) / 1e9 }
}

nonisolated struct JunkGroup: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let hue: Hue
    let what: String
    let after: String
    let safety: Safety
    /// Ticked by default, because removing it is safe for nearly everyone.
    var isSuggested = false
    /// The only places this group may clean. See SafetyGuard for how these are read.
    var places: [String] = []
    var items: [JunkItem] = []

    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    var tickedBytes: Int64 { items.reduce(0) { $0 + ($1.isOn ? $1.bytes : 0) } }
    var total: Double { Double(bytes) / 1e9 }
    var ticked: Double { Double(tickedBytes) / 1e9 }
}

/// The sea glass colours. What they look like is decided in Design/Hue.swift.
nonisolated enum Hue: String, CaseIterable, Sendable, Codable {
    case ocean, coral, lagoon, amber, violet, kelp, rose, stone
}

/// What the finders look at.
nonisolated struct Mac: Sendable {
    var places: Places
    var tree: DiskTree
    var apps: AppCatalog
    var now = Date.now
    /// Whether macOS lets LowTide look inside other apps' data.
    var hasFullAccess = true
    /// Says whether the app with this bundle ID is running.
    var isOpen: @Sendable (String) -> Bool = { _ in false }
    /// Says whether macOS knows an app with this ID anywhere on the disk.
    var isRegistered: @Sendable (String) -> Bool = { _ in false }
    var tools = Tools()
    var freed = FreedSpaces()

    func folder(_ path: String) -> Int? { tree.folder(at: places.expand(path)) }
    func totals(_ path: String) -> Totals? { folder(path).map { tree.totals[$0] } }

    /// The folders inside a folder, with their paths.
    func folders(in path: String) -> [(name: String, path: String, totals: Totals)] {
        guard let folder = folder(path) else { return [] }
        let base = tree.path(folder)
        return tree.folders(in: folder).map { (tree.name($0), base.adding(tree.name($0)), tree.totals[$0]) }
    }

    func daysAgo(_ stamp: UInt32) -> Int { max(0, Int(now.timeIntervalSince1970 - Double(stamp)) / 86_400) }

    /// A target for a folder the scan measured.
    func target(_ path: String, app: String? = nil) -> Target? {
        let path = places.expand(path)
        guard let bytes = tree.totals(at: path)?.bytes else { return Target(path, app: app, in: places) }
        return Target(path, bytes: bytes, app: app, in: places)
    }

    func item(_ id: String, _ name: String, _ note: String, _ targets: [Target], isOn: Bool = false, lock: String? = nil, forGood: Bool = false) -> JunkItem? {
        let targets = withFreedSizes(targets), bytes = targets.reduce(0) { $0 + $1.bytes }
        guard bytes > 0, !targets.isEmpty else { return nil }
        return JunkItem(id: id, name: name, note: note, bytes: bytes, isOn: isOn && lock == nil, lock: lock, removal: forGood ? .forGood(targets) : .trash(targets))
    }

    /// The same targets, without the space they share with files that stay. That doesn't come back.
    private func withFreedSizes(_ targets: [Target]) -> [Target] {
        let shared = targets.indices.filter { index in
            let target = targets[index]
            if !target.isFolder { return target.bytes >= DiskScanner.bigFile && tree.file(at: target.path)?.sharesSpace == true }
            guard let totals = tree.totals(at: target.path) else { return false }
            return totals.shared * 50 > totals.bytes
        }
        let counted = shared.reduce(0) { $0 + targets[$1].bytes }
        guard counted > 0 else { return targets }
        let part = Double(freed.measure(shared.map { places.real(targets[$0].path) })) / Double(counted)
        var targets = targets
        for index in shared { targets[index].bytes = Int64(Double(targets[index].bytes) * part) }
        return targets
    }
}

/// "3 weeks ago" for the middle of a sentence.
nonisolated func ago(_ days: Int) -> String {
    switch days {
    case ..<1: "today"
    case 1: "yesterday"
    case ..<14: "\(days) days ago"
    case ..<60: "\(days / 7) weeks ago"
    case ..<365: "\(days / 30) months ago"
    case ..<730: "over a year ago"
    default: "\(days / 365) years ago"
    }
}

nonisolated func count(_ number: Int, _ one: String, _ many: String? = nil) -> String {
    "\(number.formatted()) \(number == 1 ? one : many ?? one + "s")"
}

nonisolated extension Int64 {
    /// A size the way Finder writes it: "9.8 GB", "640 MB".
    var sizeText: String {
        let gb = Double(self) / 1e9
        if self < 1_000 { return self <= 0 ? "0 KB" : "1 KB" }
        if self < 1_000_000 { return "\(Int((Double(self) / 1e3).rounded())) KB" }
        if gb < 0.9995 { return "\(Int((Double(self) / 1e6).rounded())) MB" }
        return gb.formatted(.number.precision(.fractionLength(1))) + " GB"
    }

    /// An amount of memory the way Activity Monitor writes it. For memory, 1 GB is 1,073,741,824 bytes.
    var memoryText: String {
        let gb = Double(self) / 1_073_741_824
        if gb < 0.9995 { return "\(Int((gb * 1024).rounded())) MB" }
        return gb.formatted(.number.precision(.fractionLength(1))) + " GB"
    }
}
