import Foundation

/// Finds what the Cleanup screen offers.
nonisolated enum Everyday {
    static func groups(_ mac: Mac, inTrashAlready: [CleanupRecord] = []) -> [JunkGroup] {
        [caches(mac), installers(mac), leftovers(mac), logs(mac), iCloud(mac), mail(mac), browsers(mac), trash(mac, except: inTrashAlready)]
    }

    // MARK: App caches

    /// Folders in Caches that belong to developer tools. The Developer screen handles those.
    static let developerCaches: Set<String> = [
        "homebrew", "pip", "pip-tools", "uv", "cocoapods", "yarn", "go-build", "node-gyp", "typescript", "ms-playwright", "ms-playwright-go", "ms-playwright-mcp",
        "electron", "electron-builder", "org.swift.swiftpm", "com.apple.dt.xcode", "jetbrains", "cypress", "deno", "pnpm", "composer", "ccache", "bazel", "golangci-lint",
        "puppeteer", "poetry", "pypoetry", "gradle", "dart-tool", "carthage", "org.carthage.carthagekit",
    ]
    private static let chromiumCaches = ["Cache", "Cache.noindex", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "CachedData", "CachedExtensionVSIXs", "ShaderCache", "GrShaderCache"]

    static let cachePlaces = ["~/Library/Caches/*", "~/Library/Caches/Google/*", "~/Library/Containers/*/Data/Library/Caches/*"] + chromiumCaches.map { "~/Library/Application Support/*/\($0)/*" }

    static func caches(_ mac: Mac) -> JunkGroup {
        var group = JunkGroup(
            id: "caches", name: "App caches", symbol: "archivebox", hue: .ocean,
            what: "Files apps keep so they can open faster, like recently played music and page thumbnails.",
            after: "Apps rebuild what they need. The first launch may be a little slower.",
            safety: .comesBack, isSuggested: true,
            places: cachePlaces
        )
        var small: [Target] = [], smallCount = 0
        for one in appCaches(mac) {
            let bytes = one.targets.reduce(0) { $0 + $1.bytes }
            let isOpen = one.app.map { mac.isOpen($0.id) } ?? false
            if bytes < 20_000_000 {
                if !isOpen && bytes > 0 { small += one.targets; smallCount += 1 }
                continue
            }
            let note = one.app.flatMap { KnownApps.cacheNotes[$0.id] } ?? (one.newest > 0 ? "Last used \(ago(mac.daysAgo(one.newest)))" : "Cache")
            if let item = mac.item("caches/\(one.key)", one.name, note, one.targets, isOn: true, lock: isOpen ? "Quit \(one.name) first." : nil) { group.items.append(item) }
        }
        group.items.sort { $0.bytes > $1.bytes }
        if let item = mac.item("caches/small", count(smallCount, "other app"), "Small caches", small, isOn: true) { group.items.append(item) }
        return group
    }

    struct AppCache { var key: String; var name: String; var app: AppBundle?; var targets: [Target] = []; var newest: UInt32 = 0 }

    /// The caches of every app, from the usual folder and from inside the apps' own data.
    static func appCaches(_ mac: Mac) -> [AppCache] {
        var found: [String: AppCache] = [:]
        func add(_ targets: [Target], _ folder: String, _ app: AppBundle?, _ newest: UInt32) {
            let key = app?.id ?? folder
            var one = found[key] ?? AppCache(key: key, name: app?.name ?? friendlyName(folder), app: app)
            one.targets += targets
            one.newest = max(one.newest, newest)
            found[key] = one
        }

        for folder in mac.folders(in: "~/Library/Caches") {
            let name = folder.name.lowercased()
            if name.hasPrefix("com.apple.") || developerCaches.contains(name) { continue }
            if name == "google" {
                let chrome = mac.apps.app("com.google.Chrome")
                for part in mac.folders(in: folder.path) where part.name.hasPrefix("Chrome") {
                    add([mac.target(part.path, app: chrome?.id)].compactMap { $0 }, "Google Chrome", chrome, part.totals.newest)
                }
                continue
            }
            let app = mac.apps.owner(ofFolder: folder.name)
            // Without an app or a proper ID there's no telling whose it is, so it stays.
            guard app != nil || isID(folder.name) else { continue }
            add([mac.target(folder.path, app: app?.id)].compactMap { $0 }, folder.name, app, folder.totals.newest)
        }

        // Apps built with web technology keep their caches next to their data.
        for folder in mac.folders(in: "~/Library/Application Support") {
            guard let app = mac.apps.owner(ofFolder: folder.name) else { continue }
            let inside = mac.folders(in: folder.path)
            guard inside.contains(where: { $0.name == "Code Cache" || $0.name == "GPUCache" }) else { continue }
            for part in inside where chromiumCaches.contains(part.name) {
                add(contents(of: part.path, mac, app: app.id), folder.name, app, part.totals.newest)
            }
        }
        if mac.hasFullAccess {
            for box in mac.folders(in: "~/Library/Containers") where !box.name.hasPrefix("com.apple.") {
                guard let app = mac.apps.owner(ofFolder: box.name), let caches = mac.totals(box.path + "/Data/Library/Caches"), caches.bytes > 0 else { continue }
                add(contents(of: box.path + "/Data/Library/Caches", mac, app: app.id), box.name, app, caches.newest)
            }
        }

        return Array(found.values)
    }

    // MARK: Old installers

    static func installers(_ mac: Mac) -> JunkGroup {
        let endings = ["dmg", "pkg", "mpkg", "xip", "iso"]
        var group = JunkGroup(
            id: "installers", name: "Old installers", symbol: "shippingbox", hue: .amber,
            what: "Installer files in Downloads and on the Desktop. The ticked ones are for apps you've already installed.",
            after: "The apps keep working. You can download an installer again.",
            safety: .canPutBack, isSuggested: true,
            places: endings.flatMap { ["~/Downloads/**/*.\($0)", "~/Desktop/**/*.\($0)"] }
        )
        let folders = ["~/Downloads", "~/Desktop"].map(mac.places.expand)
        for file in mac.tree.files where endings.contains(file.name.fileExtension) {
            let path = mac.tree.path(file)
            guard folders.contains(where: path.isInside), !path.contains(".app/"), let target = Target(path, bytes: file.bytes, in: mac.places) else { continue }
            let app = mac.apps.app(forInstaller: file.name), days = mac.daysAgo(max(file.added, file.modified))
            let note = app.map { "\($0.name) \($0.version) is installed" } ?? "Downloaded \(ago(days))"
            // An installer from this week might be an update that isn't installed yet.
            if let item = mac.item("installers/\(path)", file.name, note, [target], isOn: app != nil && days >= 7) { group.items.append(item) }
        }
        group.items.sort { ($0.isOn ? 1 : 0, $0.bytes) > ($1.isOn ? 1 : 0, $1.bytes) }
        return group
    }

    // MARK: Leftovers

    /// Folders that apps leave behind. Only ones named after an exact app ID count, and only when nothing on this
    /// Mac uses that ID, or anything else from the same maker, and none of it changed for a month.
    static func leftovers(_ mac: Mac) -> JunkGroup {
        let spots: [(folder: String, ending: String, provesApp: Bool, needsAccess: Bool)] = [
            ("~/Library/Preferences", ".plist", true, false), ("~/Library/Saved Application State", ".savedState", true, false), ("~/Library/Containers", "", true, true),
            ("~/Library/Application Support", "", false, false), ("~/Library/Caches", "", false, false), ("~/Library/HTTPStorages", "", false, false),
            ("~/Library/WebKit", "", false, false), ("~/Library/Logs", "", false, false), ("~/Library/Application Scripts", "", false, false),
        ]
        var group = JunkGroup(
            id: "leftovers", name: "Leftovers from deleted apps", symbol: "puzzlepiece.extension", hue: .coral,
            what: "Settings and data from apps that are no longer on this Mac.",
            after: "If you reinstall one of these apps, it starts fresh.",
            safety: .canPutBack, isSuggested: true, places: spots.map { "\($0.folder)/*\($0.ending)" }
        )
        struct Found { var targets: [Target] = []; var newest: UInt32 = 0; var isApp = false }
        var found: [String: Found] = [:]
        for spot in spots where mac.hasFullAccess || !spot.needsAccess {
            for file in FileManager.default.names(in: mac.places.real(spot.folder)) where file.hasSuffix(spot.ending) {
                let name = String(file.dropLast(spot.ending.count)), id = AppCatalog.plainID(name)
                guard isID(id), !id.lowercased().hasPrefix("com.apple."), let target = mac.target(spot.folder + "/" + file) else { continue }
                let newest = mac.totals(spot.folder + "/" + file)?.newest ?? target.modified
                var one = found[id.lowercased()] ?? Found()
                one.targets.append(target)
                one.newest = max(one.newest, newest)
                // A folder that apps share doesn't tell which app it was for.
                one.isApp = one.isApp || spot.provesApp && id == name
                found[id.lowercased()] = one
            }
        }
        var small: [Target] = [], smallCount = 0
        for (id, one) in found {
            let days = mac.daysAgo(one.newest), bytes = one.targets.reduce(0) { $0 + $1.bytes }
            guard one.isApp, days >= 30, bytes > 0, !mac.apps.isInUse(id), !mac.isRegistered(id), !mac.isOpen(id) else { continue }
            if bytes < 5_000_000 {
                if days >= 180 { small += one.targets; smallCount += 1 }
                continue
            }
            if let item = mac.item("leftovers/\(id)", friendlyName(id), "Not used for \(days < 60 ? "\(days) days" : days < 365 ? "\(days / 30) months" : "over a year")", one.targets, isOn: days >= 180) { group.items.append(item) }
        }
        group.items.sort { $0.bytes > $1.bytes }
        if let item = mac.item("leftovers/small", count(smallCount, "other app"), "Small leftovers, not used for 6 months", small, isOn: true) { group.items.append(item) }
        return group
    }

    // MARK: Logs

    static func logs(_ mac: Mac) -> JunkGroup {
        var group = JunkGroup(
            id: "logs", name: "Logs and crash reports", symbol: "doc.text", hue: .stone,
            what: "Notes that apps and macOS write about what they did.",
            after: "Nothing changes. New logs are written as needed.",
            safety: .comesBack, isSuggested: true, places: ["~/Library/Logs/**/*"]
        )
        var logs: [Target] = [], reports: [Target] = [], apps = Set<String>()
        let base = mac.places.real("~/Library/Logs"), weekAgo = mac.now.addingTimeInterval(-7 * 86_400).stamp
        for name in FileManager.default.names(below: base) {
            // Logs from this week may still be written to, or be useful.
            guard let target = Target("~/Library/Logs/" + name, in: mac.places), !target.isFolder, target.modified < weekAgo else { continue }
            if name.hasPrefix("DiagnosticReports/") || name.hasPrefix("CrashReporter/") {
                reports.append(target)
            } else {
                logs.append(target)
                apps.insert(String(name.prefix { $0 != "/" }))
            }
        }
        group.items = [
            mac.item("logs/apps", "App logs", "\(count(apps.count, "app")), older than a week", logs, isOn: true),
            mac.item("logs/crashes", "Crash reports", "\(count(reports.count, "report")), older than a week", reports, isOn: true),
        ].compactMap { $0 }
        return group
    }

    // MARK: iCloud

    static func iCloud(_ mac: Mac) -> JunkGroup {
        var group = JunkGroup(
            id: "icloud", name: "iCloud files kept on this Mac", symbol: "icloud.and.arrow.down", hue: .lagoon,
            what: "Files that are safely in iCloud and also take up space here.",
            after: "They stay in iCloud and download again when you open them.",
            safety: .staysInCloud, places: ["~/Library/Mobile Documents/com~apple~CloudDocs/**/*", "~/Documents/**/*", "~/Desktop/**/*"]
        )
        let drive = mac.places.expand("~/Library/Mobile Documents/com~apple~CloudDocs")
        // Documents and Desktop are only in iCloud when that option is on.
        let synced = ["~/Documents", "~/Desktop"].map(mac.places.expand).filter { FileManager.default.isUbiquitousItem(at: mac.places.url($0)) }
        let old = mac.now.addingTimeInterval(-150 * 86_400).stamp
        var found: [String: (targets: [Target], newest: UInt32)] = [:]
        for file in mac.tree.files where file.touched < old && file.added < old {
            let path = mac.tree.path(file)
            guard let base = ([drive] + synced).first(where: path.isInside), isSafelyInCloud(mac.places.url(path)), let target = Target(path, bytes: file.bytes, in: mac.places) else { continue }
            let rest = path.dropFirst(base.count + 1), folder = rest.contains("/") ? String(rest.prefix { $0 != "/" }) : base == drive ? "iCloud Drive" : base.lastPathName
            var one = found[folder] ?? ([], 0)
            one.targets.append(target)
            one.newest = max(one.newest, file.touched)
            found[folder] = one
        }
        for (folder, one) in found {
            guard var item = mac.item("icloud/\(folder)", folder, "\(count(one.targets.count, "file")), not opened for \(mac.daysAgo(one.newest) / 30) months", one.targets) else { continue }
            item.removal = .evict(one.targets)
            group.items.append(item)
        }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    /// Only true when iCloud has the whole file and there's nothing left to sort out.
    static func isSafelyInCloud(_ file: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemIsUploadingKey]
        guard let now = try? file.resourceValues(forKeys: keys) else { return false }
        return now.isUbiquitousItem == true && now.ubiquitousItemIsUploaded == true && now.ubiquitousItemIsUploading != true
            && now.ubiquitousItemHasUnresolvedConflicts != true && now.ubiquitousItemDownloadingStatus == .current
    }

    // MARK: Mail attachments

    static func mail(_ mac: Mac) -> JunkGroup {
        let folder = "~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        var group = JunkGroup(
            id: "mail", name: "Mail attachments", symbol: "paperclip", hue: .kelp,
            what: "Copies of attachments you've opened in Mail.",
            after: "The originals stay in your messages.",
            safety: .comesBack, places: [folder + "/*"]
        )
        guard mac.hasFullAccess else { return group }
        var old: [Target] = [], recent: [Target] = [], oldFiles = 0, recentFiles = 0
        for target in contents(of: folder, mac, app: "com.apple.mail") {
            let totals = mac.tree.totals(at: target.path), files = Int(totals?.files ?? 1)
            if mac.daysAgo(totals?.newest ?? target.modified) >= 365 { old.append(target); oldFiles += files } else { recent.append(target); recentFiles += files }
        }
        let lock = mac.isOpen("com.apple.mail") ? "Quit Mail first." : nil
        group.items = [
            mac.item("mail/old", "Opened over a year ago", count(oldFiles, "file"), old, lock: lock),
            mac.item("mail/recent", "Opened this year", count(recentFiles, "file"), recent, lock: lock),
        ].compactMap { $0 }
        return group
    }

    // MARK: Browser data

    private static let chromiumFiles = ["History", "History-journal", "Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal", "Visited Links", "Top Sites", "Top Sites-journal"]
    private static let browserFolders: [(id: String, folder: String)] = [
        ("com.google.Chrome", "~/Library/Application Support/Google/Chrome"), ("com.microsoft.edgemac", "~/Library/Application Support/Microsoft Edge"),
        ("com.brave.Browser", "~/Library/Application Support/BraveSoftware/Brave-Browser"), ("com.vivaldi.Vivaldi", "~/Library/Application Support/Vivaldi"),
        ("company.thebrowser.Browser", "~/Library/Application Support/Arc/User Data"),
    ]
    private static let safariFiles = [
        "~/Library/Safari/History.db", "~/Library/Safari/History.db-shm", "~/Library/Safari/History.db-wal", "~/Library/Safari/History.db-lock",
        "~/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
    ]

    /// Only files that hold nothing but history and cookies. Firefox keeps bookmarks in the same file as
    /// history, so only its cookies are offered.
    static func browsers(_ mac: Mac) -> JunkGroup {
        let profiles = ["Default", "Profile *", "Guest Profile"]
        var group = JunkGroup(
            id: "browser", name: "Browser data", symbol: "safari", hue: .ocean,
            what: "History and cookies from your browsers. Bookmarks and passwords are never included.",
            after: "You'll be signed out of some websites.",
            safety: .goneForGood,
            places: browserFolders.flatMap { browser in profiles.flatMap { profile in chromiumFiles.map { "\(browser.folder)/\(profile)/\($0)" } } }
                + ["~/Library/Application Support/Firefox/Profiles/*/cookies.sqlite", "~/Library/Application Support/Firefox/Profiles/*/cookies.sqlite-wal", "~/Library/Application Support/Firefox/Profiles/*/cookies.sqlite-shm"]
                + safariFiles
        )
        func add(_ id: String, _ name: String, _ note: String, _ paths: [String]) {
            let targets = paths.compactMap { Target($0, app: id, in: mac.places) }
            if let item = mac.item("browser/\(id)", name, note, targets, lock: mac.isOpen(id) ? "Quit \(name) first." : nil, forGood: true) { group.items.append(item) }
        }
        for browser in browserFolders {
            guard let app = mac.apps.app(browser.id) else { continue }
            let folders = mac.folders(in: browser.folder).filter { folder in profiles.contains { SafetyGuard.matchesName(folder.name, $0) } }
            add(app.id, app.name, "History and cookies", folders.flatMap { folder in chromiumFiles.map { folder.path + "/" + $0 } })
        }
        if let app = mac.apps.app("org.mozilla.firefox") {
            let folders = mac.folders(in: "~/Library/Application Support/Firefox/Profiles")
            add(app.id, app.name, "Cookies", folders.flatMap { folder in ["cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"].map { folder.path + "/" + $0 } })
        }
        if mac.hasFullAccess { add("com.apple.Safari", "Safari", "History and cookies", safariFiles) }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    // MARK: Trash

    static func trash(_ mac: Mac, except records: [CleanupRecord]) -> JunkGroup {
        var group = JunkGroup(
            id: "trash", name: "Trash", symbol: "trash", hue: .coral,
            what: "Things you've already thrown away.",
            after: "Emptying the Trash can't be undone.",
            safety: .goneForGood, places: ["~/.Trash/*"]
        )
        guard mac.hasFullAccess else { return group }
        // Cleanups that can still be put back are counted in History, not here.
        let ours = Set(records.filter(\.isWaiting).flatMap { [$0.folder] + $0.items.map(\.now) }.compactMap { $0 })
        var rest: [Target] = [], oldest = 0
        for target in contents(of: "~/.Trash", mac).filter({ !ours.contains(mac.places.real($0.path)) }).sorted(by: { $0.bytes > $1.bytes }) {
            let days = mac.daysAgo(addedDate(mac.places.real(target.path)) ?? target.modified)
            if group.items.count < 4 && target.bytes >= 100_000_000 {
                if let item = mac.item("trash/\(target.path)", target.path.lastPathName, "In the Trash \(days == 0 ? "since today" : "for \(count(days, "day"))")", [target], forGood: true) { group.items.append(item) }
            } else {
                rest.append(target)
                oldest = max(oldest, days)
            }
        }
        if let item = mac.item("trash/rest", count(rest.count, group.items.isEmpty ? "item" : "other item"), oldest == 0 ? "In the Trash since today" : "In the Trash for up to \(count(oldest, "day"))", rest, forGood: true) { group.items.append(item) }
        return group
    }

    // MARK: Helpers

    /// Everything directly inside a folder.
    static func contents(of folder: String, _ mac: Mac, app: String? = nil) -> [Target] {
        FileManager.default.names(in: mac.places.real(folder)).filter { $0 != ".DS_Store" }.compactMap { mac.target(folder + "/" + $0, app: app) }
    }

    /// True for names like "com.example.app": a web address written backwards.
    static func isID(_ name: String) -> Bool {
        guard let parts = name.wholeMatch(of: /([A-Za-z]+)(\.[A-Za-z0-9_-]+){2,}/) else { return false }
        return parts.1.count == 2 || webEndings.contains(parts.1.lowercased())
    }
    /// Besides the two letters of a country.
    private static let webEndings: Set<String> = [
        "com", "org", "net", "edu", "gov", "info", "biz", "name", "pro", "xyz", "app", "dev", "company", "cloud", "tech", "software", "studio", "design", "tools",
        "online", "site", "store", "shop", "games", "life", "live", "digital", "network", "systems", "media", "video", "audio", "photo", "photos", "zone", "world",
        "works", "team", "space", "today", "email", "social", "website", "one", "art", "fun", "page", "build", "codes", "technology", "solutions", "labs",
    ]

    /// "com.example.photo-editor" → "Photo editor"
    static func friendlyName(_ id: String) -> String {
        guard isID(id) else { return id }
        let parts = id.split(separator: ".").map(String.init)
        let name = parts.dropFirst(2).filter { !["mac", "macos", "app", "desktop", "client"].contains($0.lowercased()) }.last ?? parts[1]
        let words = name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static func addedDate(_ path: String) -> UInt32? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate?.stamp
    }
}
