import Foundation

/// An installed app with everything it stores on this Mac.
nonisolated struct InstalledApp: Identifiable, Sendable, Equatable {
    let bundle: AppBundle
    /// The app itself. Nil when the scan couldn't measure it.
    var app: Target?
    /// Settings, projects and downloads.
    var data: [Target] = []
    /// Things it makes again by itself.
    var caches: [Target] = []
    /// Caches that sit inside a data folder. They're cleared with the caches, and leave with the data.
    var innerCaches: [Target] = []

    var id: String { bundle.id }
    var name: String { bundle.name }
    var appBytes: Int64 { app?.bytes ?? 0 }
    var cacheBytes: Int64 { (caches + innerCaches).reduce(0) { $0 + $1.bytes } }
    var dataBytes: Int64 { max(0, data.reduce(0) { $0 + $1.bytes } - innerCaches.reduce(0) { $0 + $1.bytes }) }
    var bytes: Int64 { appBytes + dataBytes + cacheBytes }
}

/// Finds the files that belong to an app. A folder only counts when its name is exactly the app's ID or name.
nonisolated enum AppFiles {
    private static let spots: [(folder: String, ending: String, needsAccess: Bool)] = [
        ("~/Library/Application Support", "", false), ("~/Library/Preferences", ".plist", false), ("~/Library/Saved Application State", ".savedState", false),
        ("~/Library/HTTPStorages", "", false), ("~/Library/WebKit", "", false), ("~/Library/Logs", "", false), ("~/Library/Application Scripts", "", false),
        ("~/Library/LaunchAgents", ".plist", false), ("~/Library/Containers", "", true), ("~/Library/Group Containers", "", true),
    ]
    /// Data that sits deeper, under the maker's name.
    private static let deeper: [String: [String]] = [
        "com.google.Chrome": ["~/Library/Application Support/Google/Chrome"], "com.brave.Browser": ["~/Library/Application Support/BraveSoftware/Brave-Browser"],
    ]

    /// Where an app's own files may be removed from.
    static let approvedData = spots.map { "\($0.folder)/*" } + deeper.values.flatMap { $0 }
    static let approvedApps = ["/Applications/**/*.app", "~/Applications/**/*.app"]

    static func all(_ mac: Mac) -> [InstalledApp] {
        let caches = Dictionary(grouping: Everyday.appCaches(mac), by: { $0.app?.id ?? "" })
        var found = mac.apps.apps.map { InstalledApp(bundle: $0, app: mac.target($0.path, app: $0.id)) }
        let index = Dictionary(uniqueKeysWithValues: found.enumerated().map { ($1.id, $0) })

        for spot in spots where mac.hasFullAccess || !spot.needsAccess {
            for name in FileManager.default.names(in: mac.places.real(spot.folder)) where name.hasSuffix(spot.ending) {
                guard let owner = mac.apps.owner(ofFolder: AppCatalog.plainID(String(name.dropLast(spot.ending.count)))), let at = index[owner.id], let target = mac.target(spot.folder + "/" + name, app: owner.id) else { continue }
                found[at].data.append(target)
            }
        }
        for (id, folders) in deeper {
            guard let at = index[id] else { continue }
            found[at].data += folders.compactMap { mac.folder($0) == nil ? nil : mac.target($0, app: id) }
        }
        for at in found.indices {
            let targets = caches[found[at].id]?.flatMap(\.targets) ?? []
            found[at].innerCaches = targets.filter { cache in found[at].data.contains { cache.path.isInside($0.path) } }
            found[at].caches = targets.filter { cache in !found[at].data.contains { cache.path.isInside($0.path) } }
        }
        return found
    }
}
