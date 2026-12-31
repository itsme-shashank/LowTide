import CoreServices
import Foundation

/// An app in the Applications folder.
nonisolated struct AppBundle: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable { case appStore = "App Store", homebrew = "Homebrew", website = "Website" }

    /// The bundle ID, such as "com.apple.Safari".
    let id: String
    /// The name Finder shows.
    let name: String
    let path: String
    let version: String
    var source = Source.website
    /// Where the app itself looks for updates, if it says so.
    var feed: URL?
    var opened: Date?
    /// Other names its folders may have.
    var otherNames: Set<String> = []

    /// The name of the file, which can differ from the one Finder shows: "Keynote Creator Studio" for Keynote.
    var fileName: String { String(path.lastPathName.dropLast(4)) }
}

/// Every app on this Mac, and the IDs of helpers and plug-ins that belong to something installed.
nonisolated struct AppCatalog: Sendable {
    var apps: [AppBundle]
    var otherIDs: Set<String> = []

    // MARK: Reading

    static func read(_ places: Places, lastOpened: (String) -> Date?, shownName: (String) -> String) -> AppCatalog {
        let casks = homebrewApps(places)
        let apps = ["/Applications", "~/Applications"].flatMap { bundles(in: places.expand($0), depth: 3, places) }.compactMap { path -> AppBundle? in
            guard let info = info(path, places), let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else { return nil }
            let real = places.real(path), file = String(path.lastPathName.dropLast(4))
            let isFromStore = FileManager.default.fileExists(atPath: real + "/Contents/_MASReceipt/receipt")
            return AppBundle(
                id: id, name: shownName(real), path: path,
                version: info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? "",
                source: isFromStore ? .appStore : casks.contains(file) ? .homebrew : .website,
                feed: (info["SUFeedURL"] as? String).flatMap(URL.init(string:)),
                opened: lastOpened(real),
                otherNames: Set([file] + [info["CFBundleName"], info["CFBundleDisplayName"], info["CFBundleExecutable"]].compactMap { $0 as? String })
            )
        }
        var seen = Set<String>()
        return AppCatalog(apps: apps.filter { seen.insert($0.id).inserted }, otherIDs: helperIDs(places))
    }

    /// The name Finder shows. Asking for it makes macOS remember the app, so tests with pretend apps don't.
    static func finderName(_ path: String) -> String {
        let shown = FileManager.default.displayName(atPath: path)
        return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }

    private static func bundles(in folder: String, depth: Int, _ places: Places) -> [String] {
        guard depth > 0 else { return [] }
        return FileManager.default.names(in: places.real(folder)).sorted().flatMap { name -> [String] in
            let path = folder.adding(name)
            if name.hasPrefix(".") { return [] }
            if name.hasSuffix(".app") { return [path] }
            var info = stat()
            guard lstat(places.real(path), &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return [] }
            return bundles(in: path, depth: depth - 1, places)
        }
    }

    private static func info(_ bundle: String, _ places: Places) -> [String: Any]? {
        for inside in ["/Contents/Info.plist", "/Info.plist"] {
            if let data = FileManager.default.contents(atPath: places.real(bundle) + inside),
               let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] { return info }
        }
        return nil
    }

    /// Homebrew keeps a link to every app it installed.
    private static func homebrewApps(_ places: Places) -> Set<String> {
        var names = Set<String>()
        for room in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            for path in FileManager.default.names(below: places.real(room)) where path.hasSuffix(".app") {
                names.insert(String(path.lastPathName.dropLast(4)))
            }
        }
        return names
    }

    /// Things that keep running or load into other apps without being in the Applications folder.
    private static func helperIDs(_ places: Places) -> Set<String> {
        var ids = Set<String>()
        // Some parts of macOS don't have an Apple ID, such as the printing system.
        for folder in ["/System/Library/LaunchDaemons", "/System/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/LaunchAgents", "~/Library/LaunchAgents", "/Library/PrivilegedHelperTools"] {
            for name in FileManager.default.names(in: places.real(folder)) {
                ids.insert(name.hasSuffix(".plist") ? String(name.dropLast(6)) : name)
            }
        }
        let plugIns = [
            "PreferencePanes", "QuickLook", "Input Methods", "Internet Plug-Ins", "Screen Savers", "Services", "Spotlight", "Extensions",
            "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/CLAP", "Audio/Plug-Ins/HAL", "Application Support/Avid/Audio/Plug-Ins",
        ]
        func look(in folder: String, depth: Int) {
            for name in FileManager.default.names(in: places.real(folder)) {
                let path = folder + "/" + name
                if let id = info(path, places)?["CFBundleIdentifier"] as? String {
                    ids.insert(id)
                } else if depth > 1 && name.fileExtension.isEmpty {
                    // Some makers put theirs in a folder of their own.
                    look(in: path, depth: depth - 1)
                }
            }
        }
        for folder in plugIns { look(in: "/Library/" + folder, depth: 3); look(in: "~/Library/" + folder, depth: 3) }
        return ids
    }

    /// When Spotlight says an app was last opened.
    static func spotlightDate(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    // MARK: Finding an app

    func app(_ id: String) -> AppBundle? { apps.first { $0.id.caseInsensitiveCompare(id) == .orderedSame } }

    /// The app a folder belongs to, when its name is exactly the app's ID or one of its names.
    func owner(ofFolder name: String) -> AppBundle? {
        if let app = app(name) ?? KnownApps.owners[name.lowercased()].flatMap({ self.app($0) }) { return app }
        // Helpers use the app's ID with something added: "com.example.app.helper".
        if let app = apps.filter({ name.lowercased().hasPrefix($0.id.lowercased() + ".") }).max(by: { $0.id.count < $1.id.count }) { return app }
        let named = apps.filter { app in ([app.name] + app.otherNames).contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
        return named.count == 1 ? named[0] : nil
    }

    /// True when an ID belongs to something installed, or to a maker whose other software is installed.
    /// Makers share folders between their apps, so those are never called leftovers.
    func isInUse(_ id: String) -> Bool {
        let wanted = id.lowercased(), maker = Self.maker(wanted)
        return KnownApps.makersWithoutApps.contains(maker) || (apps.map(\.id) + otherIDs).contains { known in
            let known = known.lowercased()
            return known == wanted || Self.maker(known) == maker
        }
    }

    /// Folders that apps share carry a team code or "group." in front of the ID: "ABCDE12345.group.com.example.app".
    static func plainID(_ name: String) -> String { name.replacing(/^([A-Z0-9]{10}\.)?(group\.)?/, with: "") }

    /// "com.example.app" → "com.example"
    static func maker(_ id: String) -> String { id.split(separator: ".").prefix(2).joined(separator: ".") }

    /// The installed app an installer file is for: "Figma-arm64.dmg" → Figma.
    func app(forInstaller file: String) -> AppBundle? {
        let words = Self.words(file)
        let joined = words.joined()
        if let known = KnownApps.installers.first(where: { joined.hasPrefix($0.key) }), let app = app(known.value) { return app }
        return apps.filter { app in
            Set([app.name, app.fileName]).contains { name in
                let name = Self.words(name), whole = name.joined()
                return whole.count >= 3 && (words.starts(with: name) || joined == whole)
            }
        }.max { $0.name.count < $1.name.count }
    }

    /// The words of a file name that say what it is, without versions and chip names.
    static func words(_ name: String) -> [String] {
        let noise: Set<String> = [
            "mac", "macos", "macosx", "osx", "darwin", "arm64", "aarch64", "arm", "x64", "x86", "64", "amd64", "intel", "universal", "apple", "silicon",
            "installer", "install", "setup", "latest", "stable", "release", "beta", "final", "app", "dmg", "pkg", "mpkg", "xip", "iso", "zip",
        ]
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let kept = words.filter { word in
            !noise.contains(word) && !word.allSatisfy(\.isNumber) && word.wholeMatch(of: /v?\d+[a-z]?\d*/) == nil
        }
        return kept.isEmpty ? words.prefix(1).map { $0 } : kept
    }
}

/// Facts about well-known apps whose folders don't carry the app's own name.
nonisolated enum KnownApps {
    /// Folder name → bundle ID.
    static let owners: [String: String] = [
        "code": "com.microsoft.VSCode", "discord": "com.hnc.Discord", "google/chrome": "com.google.Chrome", "chrome": "com.google.Chrome",
        "claude": "com.anthropic.claudefordesktop", "cursor": "com.todesktop.230313mzl4w4u92", "firefox": "org.mozilla.firefox", "mozilla": "org.mozilla.firefox",
        "slack": "com.tinyspeck.slackmacgap", "spotify": "com.spotify.client", "zoom.us": "us.zoom.xos", "microsoft edge": "com.microsoft.edgemac",
        "brave-browser": "com.brave.Browser", "arc": "company.thebrowser.Browser", "steam": "com.valvesoftware.steam", "notion": "notion.id",
        "figma": "com.figma.Desktop", "vivaldi": "com.vivaldi.Vivaldi", "signal": "org.whispersystems.signal-desktop",
    ]

    /// Parts of macOS that don't have an Apple ID, such as Shortcuts and Kerberos, and Java, which runs other programs.
    static let makersWithoutApps: Set<String> = ["is.workflow", "edu.mit", "org.ruby-lang", "org.twain", "com.tcltk", "fr.apdu", "net.java"]

    /// The start of an installer's name → bundle ID.
    static let installers: [String: String] = [
        "vscode": "com.microsoft.VSCode", "googlechrome": "com.google.Chrome", "zoominstaller": "us.zoom.xos", "zoomus": "us.zoom.xos",
        "firefox": "org.mozilla.firefox", "teams": "com.microsoft.teams2", "microsoftteams": "com.microsoft.teams2",
    ]

    /// What an app keeps in its cache.
    static let cacheNotes: [String: String] = [
        "com.spotify.client": "Recently played music", "com.google.Chrome": "Saved pages and images", "com.tinyspeck.slackmacgap": "Images and file previews",
        "com.figma.Desktop": "Offline copies of open files", "com.hnc.Discord": "Images and video previews", "org.mozilla.firefox": "Saved pages and images",
        "com.microsoft.edgemac": "Saved pages and images", "com.brave.Browser": "Saved pages and images", "company.thebrowser.Browser": "Saved pages and images",
        "com.microsoft.VSCode": "Editor and extension files", "com.anthropic.claudefordesktop": "Saved pages and images", "com.valvesoftware.steam": "Store pages and images",
    ]
}
