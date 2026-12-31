import Foundation

/// One piece on the storage map: an area, a folder, a large file, or a bundle of smaller things.
nonisolated struct StorageNode: Identifiable, Hashable, Sendable {
    /// What can be done with it from the map.
    enum Action: Hashable, Sendable { case trash, cleanup, developer, apps, access, nothing }

    /// The path, or a word and a path: "area:photos", "rest:/Users/you/Movies".
    let id: String
    var name: String
    var symbol: String
    var hue: Hue
    var bytes: Int64
    /// The part nobody opened for a year.
    var forgotten: Int64 = 0
    /// The part that apps make again by themselves.
    var comesBack: Int64 = 0
    /// The real folder or file, when there's exactly one.
    var path: String?
    var newest: UInt32 = 0
    var what = ""
    var after = ""
    var safety = Safety.neverTouched
    var action = Action.nothing
    var children: [StorageNode] = []
    /// True when there's more to see inside, even if it isn't loaded yet.
    var canOpen = false

    var gb: Double { Double(bytes) / 1e9 }
}

/// Turns a scan into the pieces on the map, two levels at a time.
nonisolated struct MapBuilder: Sendable {
    /// The most pieces shown at once, and inside each piece.
    static let outer = 14
    static let inner = 7

    private let mac: Mac
    private let space: DiskSpace
    private let guardian: SafetyGuard
    private let personal: [String]
    /// Folder → the area it starts.
    private let claims: [Int: String]
    /// What to take away from a folder because it's shown in another area.
    private let carved: [Int: Totals]
    /// Bytes below each folder that come back by themselves, and the folders that do so completely.
    private let returning: [Int: Int64]
    private let returningFolders: Set<Int>

    private var tree: DiskTree { mac.tree }

    /// - Parameter returning: things that apps make again, found by the cleanup lists.
    init(_ mac: Mac, space: DiskSpace, returning targets: [Target] = []) {
        self.mac = mac
        self.space = space
        guardian = SafetyGuard(places: mac.places)
        personal = Self.personalPlaces(mac.places)

        let tree = mac.tree
        var claims: [Int: String] = [:]
        for area in Area.flat {
            for path in area.paths { for folder in Self.folders(matching: path, mac) { claims[folder] = area.id } }
        }
        var carved: [Int: Totals] = [:]
        for folder in claims.keys where folder != 0 {
            var above = tree.parent(folder)
            while true {
                carved[above, default: Totals()] += tree.totals[folder]
                if claims[above] != nil || above == 0 { break }
                above = tree.parent(above)
            }
        }
        self.claims = claims
        self.carved = carved

        var returning: [Int: Int64] = [:], whole = Set<Int>()
        for target in targets {
            guard var folder = tree.folder(at: target.isFolder ? target.path : target.path.parentPath) else { continue }
            if target.isFolder {
                whole.insert(folder)
                if claims[folder] != nil { continue }
                folder = tree.parent(folder)
            }
            // Counts up to where the area starts, because the areas above don't show it.
            while true {
                returning[folder, default: 0] += target.bytes
                if folder == 0 || claims[folder] != nil { break }
                folder = tree.parent(folder)
            }
        }
        self.returning = returning
        returningFolders = whole
    }

    /// Finds the folders for a path whose last name may contain "*".
    private static func folders(matching path: String, _ mac: Mac) -> [Int] {
        let path = mac.places.expand(path)
        guard path.contains("*") else { return mac.tree.folder(at: path).map { [$0] } ?? [] }
        guard let parent = mac.tree.folder(at: path.parentPath) else { return [] }
        return mac.tree.folders(in: parent).filter { SafetyGuard.matchesName(mac.tree.name($0), path.lastPathName) }
    }

    /// Where people keep their own files. Only things in here can go to the Trash from the map or the large files list.
    static func personalPlaces(_ places: Places) -> [String] {
        let usual = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
        let others = FileManager.default.names(in: places.real("~")).filter { !$0.hasPrefix(".") && !usual.contains($0) && !["Library", "Applications", "Public"].contains($0) }
        return usual.map { "~/\($0)/**/*" } + others.flatMap { ["~/\($0)", "~/\($0)/**/*"] } + ["/Users/Shared/**/*"]
    }

    // MARK: Opening pieces

    /// The whole disk, with its areas and what's inside them.
    func root() -> StorageNode {
        var root = opened(StorageNode(id: "/", name: "This Mac", symbol: "internaldrive.fill", hue: .ocean, bytes: 0, what: "Everything on this Mac's disk.", canOpen: true))
        root.bytes = root.children.reduce(0) { $0 + $1.bytes }
        root.forgotten = root.children.reduce(0) { $0 + $1.forgotten }
        root.comesBack = root.children.reduce(0) { $0 + $1.comesBack }
        return root
    }

    /// The same piece, with what's inside it loaded two levels deep.
    func opened(_ node: StorageNode) -> StorageNode {
        var node = node
        node.children = inside(node.id, limit: Self.outer).map { child in
            guard child.canOpen else { return child }
            var child = child
            child.children = inside(child.id, limit: Self.inner)
            return child
        }
        return node
    }

    /// Space used by each area, for the daily record behind "What grew".
    func areaTotals() -> [String: Totals] {
        var result: [String: Totals] = [:]
        for (folder, id) in claims { result[id, default: Totals()] += totals(folder) }
        result["macos", default: Totals()].bytes += space.systemUsed
        return result
    }

    private func inside(_ id: String, limit: Int) -> [StorageNode] {
        if id == "/" { return (Area.all.compactMap(node) + [hidden()].compactMap { $0 }).sorted { $0.bytes > $1.bytes } }
        if id.hasPrefix("rest:") {
            let base = String(id.dropFirst(5))
            return tidy(Array(parts(of: base).dropFirst(Self.outer - 1)), in: base, limit: limit, isRest: true)
        }
        if let area = area(id), !area.inside.isEmpty { return area.inside.compactMap(node).sorted { $0.bytes > $1.bytes } }
        return tidy(parts(of: id), in: id, limit: limit, isRest: false)
    }

    private func area(_ id: String) -> Area? { id.hasPrefix("area:") ? Area.named(String(id.dropFirst(5))) : nil }
    private func claimed(by area: Area) -> [Int] { claims.filter { $0.value == area.id }.keys.sorted() }

    // MARK: Areas

    private func node(for area: Area) -> StorageNode? {
        var node = StorageNode(id: "area:" + area.id, name: area.name, symbol: area.symbol, hue: area.hue, bytes: 0, what: area.what, after: area.after, safety: area.safety)
        if area.inside.isEmpty {
            let folders = claimed(by: area), sum = folders.reduce(Totals()) { $0 + totals($1) }
            node.bytes = sum.bytes + (area.id == "macos" ? space.systemUsed : 0)
            node.forgotten = area.id == "macos" ? 0 : sum.forgotten
            node.newest = sum.newest
            node.comesBack = folders.reduce(0) { $0 + comesBack($1) }
            node.path = folders.count == 1 && area.id != "macos" ? tree.path(folders[0]) : nil
            node.canOpen = sum.bytes > 0
        } else {
            let children = area.inside.compactMap(self.node)
            node.bytes = children.reduce(0) { $0 + $1.bytes }
            node.forgotten = children.reduce(0) { $0 + $1.forgotten }
            node.comesBack = children.reduce(0) { $0 + $1.comesBack }
            node.newest = children.map(\.newest).max() ?? 0
            node.canOpen = true
        }
        node.action = switch area.id {
        case "developer", "xcode", "android", "docker", "models", "agents", "packages": .developer
        case "apps", "library": .apps
        case "icloud": .cleanup
        default: .nothing
        }
        return node.bytes > 0 ? node : nil
    }

    /// Space that's in use but not in any folder LowTide could read.
    private func hidden() -> StorageNode? {
        let bytes = space.dataUsed - tree.totals[0].bytes
        guard bytes > 100_000_000 else { return nil }
        let canSee = mac.hasFullAccess
        return StorageNode(
            id: "area:hidden", name: canSee ? "Hidden by macOS" : "Hidden from LowTide", symbol: "eye.slash.fill", hue: .stone, bytes: bytes,
            what: canSee ? "Space macOS uses without showing files for it, such as Time Machine snapshots and its search index."
                : "Folders LowTide can't look into yet, such as Photos, Mail, Messages and data inside apps, and some space macOS uses itself.",
            after: canSee ? "macOS manages this by itself." : "Give LowTide access to see what's in here.",
            action: canSee ? .nothing : .access
        )
    }

    // MARK: Folders and files

    /// A folder or file before it becomes a piece. Folders can hold thousands, and only the biggest are drawn.
    private struct Part {
        enum Kind { case folder(Int), file(FileEntry, String), system }
        var kind: Kind
        var name: String
        var bytes: Int64
        var forgotten: Int64
        var comesBack: Int64
        var newest: UInt32
    }

    /// What's directly inside an area or folder, biggest first.
    private func parts(of id: String) -> [Part] {
        var found: [Part] = []
        if let area = area(id) {
            let folders = claimed(by: area)
            // Both Applications folders read as one. Other areas with several folders show each of them.
            found = folders.count == 1 || area.id == "apps" ? folders.flatMap(parts) : folders.map(part)
            if area.id == "macos" { found.append(Part(kind: .system, name: "macOS itself", bytes: space.systemUsed, forgotten: 0, comesBack: 0, newest: 0)) }
        } else if let folder = tree.folder(at: id) {
            found = parts(in: folder)
        }
        return found.filter { $0.bytes > 0 }.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
    }

    private func parts(in folder: Int) -> [Part] {
        let path = tree.path(folder), isReturning = isReturning(folder)
        return tree.folders(in: folder).filter { claims[$0] == nil }.map(part) + tree.files(in: folder).map { file in
            Part(kind: .file(file, path), name: file.name, bytes: file.counted, forgotten: file.isForgotten ? file.counted : 0, comesBack: isReturning ? file.counted : 0, newest: max(file.touched, file.added))
        }
    }

    private func part(_ folder: Int) -> Part {
        let sum = totals(folder)
        return Part(kind: .folder(folder), name: tree.name(folder), bytes: sum.bytes, forgotten: sum.forgotten, comesBack: comesBack(folder), newest: sum.newest)
    }

    private func totals(_ folder: Int) -> Totals { carved[folder].map { tree.totals[folder].without($0) } ?? tree.totals[folder] }

    private func isReturning(_ folder: Int) -> Bool {
        var above = folder
        while above > 0 {
            if returningFolders.contains(above) { return true }
            above = tree.parent(above)
        }
        return false
    }

    private func comesBack(_ folder: Int) -> Int64 {
        isReturning(folder) ? totals(folder).bytes : min(returning[folder] ?? 0, totals(folder).bytes)
    }

    /// Draws the biggest parts and bundles the rest, so the map stays readable.
    private func tidy(_ parts: [Part], in id: String, limit: Int, isRest: Bool) -> [StorageNode] {
        let whole = isRest ? parts.reduce(0) { $0 + $1.bytes } : total(of: id)
        let shown = parts.count > limit ? Array(parts.prefix(limit - 1)) : parts, rest = parts.dropFirst(shown.count)
        var nodes = recoloured(shown.map(node))
        if !rest.isEmpty {
            nodes.append(StorageNode(
                id: "rest:" + id, name: count(rest.count, "smaller item"), symbol: "square.stack.3d.up.fill", hue: .stone,
                bytes: rest.reduce(0) { $0 + $1.bytes }, forgotten: rest.reduce(0) { $0 + $1.forgotten }, comesBack: rest.reduce(0) { $0 + $1.comesBack },
                newest: rest.map(\.newest).max() ?? 0, what: "The smaller things in here.", canOpen: !isRest
            ))
        }
        // Files under 1 MB are only added up during the scan.
        let small = whole - parts.reduce(0) { $0 + $1.bytes }
        if small > 0 {
            nodes.append(StorageNode(id: "files:" + id, name: "Small files", symbol: "doc.on.doc.fill", hue: .stone, bytes: small, what: "Files smaller than 1 MB each."))
        }
        return nodes.sorted { $0.bytes > $1.bytes }
    }

    private func total(of id: String) -> Int64 {
        if let area = area(id) { return claimed(by: area).reduce(area.id == "macos" ? space.systemUsed : 0) { $0 + totals($1).bytes } }
        return tree.folder(at: id).map { totals($0).bytes } ?? 0
    }

    /// Neighbours get different colours, and a folder keeps its colour from one visit to the next.
    private func recoloured(_ nodes: [StorageNode]) -> [StorageNode] {
        let palette: [Hue] = [.ocean, .coral, .lagoon, .amber, .violet, .kelp, .rose]
        var recent: [Hue] = []
        return nodes.map { node in
            var node = node
            let start = node.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
            let choices = [node.hue].filter { $0 != .stone } + (0..<palette.count).map { palette[(start + $0) % palette.count] }
            node.hue = choices.first { !recent.contains($0) } ?? node.hue
            recent = Array((recent + [node.hue]).suffix(3))
            return node
        }
    }

    // MARK: Words

    private func node(for part: Part) -> StorageNode {
        switch part.kind {
        case .system:
            return StorageNode(id: "area:system", name: part.name, symbol: "apple.logo", hue: .stone, bytes: part.bytes, what: "The system, its startup files and memory swap.", after: "LowTide never touches this.")
        case .file(let file, let folder):
            let kind = FileKind.of(file.name), path = folder.adding(file.name)
            var node = piece(part, path, kind.symbol, kind.hue)
            node.what = file.opened > 0 ? "\(kind.sentence). Last opened \(ago(mac.daysAgo(file.touched)))." : "\(kind.sentence). Last changed \(ago(mac.daysAgo(file.modified)))."
            settle(&node, nil)
            return node
        case .folder(let index):
            let path = tree.path(index), short = mac.places.short(path), fact = FolderFact.known[short]
            let owner = short.hasPrefix("~/Library/") ? mac.apps.owner(ofFolder: part.name) : nil
            var node = piece(part, path, fact?.symbol ?? "folder.fill", .stone)
            let used = part.newest > 0 ? " Last used \(ago(mac.daysAgo(part.newest)))." : ""
            if mac.places.isPackage(part.name) {
                let kind = FileKind.of(part.name), app = kind == .app ? mac.apps.apps.first { $0.path == path } : nil
                node.name = (part.name as NSString).deletingPathExtension
                node.symbol = kind == .other ? "shippingbox.fill" : kind.symbol
                node.hue = kind.hue
                let opened = app?.opened.map { " Last opened \(ago(mac.daysAgo($0.stamp)))." }
                node.what = kind == .app ? "An app\(app?.source == .appStore ? " from the App Store" : "")." + (opened ?? "") : part.name.hasSuffix(".photoslibrary") ? "Every photo and video in the Photos app." : kind.sentence + "." + used
            } else {
                node.canOpen = !tree.files(in: index).isEmpty || tree.folders(in: index).contains { claims[$0] == nil && tree.totals[$0].bytes > 0 }
                if let fact {
                    node.name = fact.name ?? node.name
                    node.what = fact.what
                } else if let owner {
                    node.name = owner.name
                    node.symbol = "app.fill"
                    node.what = "Data kept by \(owner.name)." + used
                } else {
                    node.what = "A folder with \(count(Int(totals(index).files), "file"))." + used
                }
            }
            if fact == nil, let owner {
                node.action = .apps
                node.after = "Clear the data of \(owner.name) on the Apps screen."
            }
            settle(&node, fact)
            return node
        }
    }

    private func piece(_ part: Part, _ path: String, _ symbol: String, _ hue: Hue) -> StorageNode {
        StorageNode(id: path, name: part.name, symbol: symbol, hue: hue, bytes: part.bytes, forgotten: part.forgotten, comesBack: part.comesBack, path: path, newest: part.newest)
    }

    /// Decides what can be done with a piece, and says so.
    private func settle(_ node: inout StorageNode, _ fact: FolderFact?) {
        guard let path = node.path else { return }
        let short = mac.places.short(path), drive = "~/Library/Mobile Documents/com~apple~CloudDocs"
        let fact = fact ?? (short.hasPrefix(drive + "/") ? FolderFact.known[drive] : nil)
        if (try? guardian.checkPlace(path, approved: personal)) != nil {
            node.safety = .canPutBack
            node.action = .trash
            node.after = "You can put it back for 7 days."
        } else if short.hasSuffix(".photoslibrary") {
            node.after = "Use the Photos app to delete pictures."
        } else if node.comesBack > 0 && node.comesBack >= node.bytes / 2 {
            let isDeveloper = ["~/Library/Developer", "~/.", "/opt", "~/Library/Caches/Homebrew"].contains { short.hasPrefix($0) }
            node.safety = .comesBack
            node.action = isDeveloper ? .developer : .cleanup
            node.after = fact.flatMap { $0.after.isEmpty ? nil : $0.after } ?? "It comes back by itself when it's needed."
        } else if short.hasSuffix(".app") {
            node.action = .apps
            node.after = "Uninstall it on the Apps screen, so its data goes too."
        } else {
            if let fact { node.action = fact.action }
            if let after = fact?.after, !after.isEmpty { node.after = after }
            if node.after.isEmpty { node.after = "LowTide leaves this alone, because macOS or your apps may need it." }
        }
    }
}
