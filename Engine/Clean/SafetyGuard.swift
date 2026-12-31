import Foundation

/// Something LowTide could remove, and what it looked like when it was found.
nonisolated struct Target: Hashable, Sendable, Codable {
    var path: String
    var bytes: Int64
    var fileID: UInt64
    var isFolder: Bool
    var modified: UInt32
    /// The app this belongs to. It's left alone while that app is open.
    var app: String?
    /// For duplicates: the copy that stays. It has to be there, or this one may be the last.
    var keeper: Keeper?

    /// Any change to these means it may not be a copy any more.
    struct Keeper: Hashable, Sendable, Codable {
        var path: String
        var fileID: UInt64
        var size: Int64
        var seconds: Int
        var nanoseconds: Int

        init(path: String, _ info: stat) {
            self.path = path
            fileID = UInt64(info.st_ino)
            size = Int64(info.st_size)
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
}

nonisolated extension Target {
    /// Looks at the item as it is right now. Returns nil if it's missing or is a link.
    init?(_ path: String, bytes: Int64? = nil, app: String? = nil, in places: Places) {
        var info = stat()
        guard lstat(places.real(path), &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFDIR || kind == S_IFREG else { return nil }
        self.path = places.expand(path)
        self.bytes = bytes ?? Int64(info.st_blocks) * 512
        fileID = UInt64(info.st_ino)
        isFolder = kind == S_IFDIR
        modified = UInt32(clamping: info.st_mtimespec.tv_sec)
        self.app = app
    }
}

/// Why something was left alone.
nonisolated enum Refusal: Error, Equatable, Sendable, Codable {
    case notApproved, protectedByYou, neverTouched, changed, missing, isLink, otherDisk, inUse, needsFinder, lastCopy, notInCloud, diskFull
    case failed(String)

    /// Follows a name or a number: "Spotify: The app is open." and "3 items: Changed since the scan."
    var reason: String {
        switch self {
        case .notApproved: "Not in a place LowTide cleans."
        case .protectedByYou: "In a folder you protect."
        case .neverTouched: "Something LowTide never touches."
        case .changed: "Changed since the scan."
        case .missing: "Already gone."
        case .isLink: "Only a link to somewhere else."
        case .otherDisk: "On another disk."
        case .inUse: "The app is open."
        case .lastCopy: "Kept, because the other copy changed or is gone."
        case .notInCloud: "Not completely in iCloud yet."
        case .needsFinder: "macOS lets only Finder move this, so do it there."
        case .diskFull: "Your disk is too full to move it to the Trash."
        case .failed(let why): why
        }
    }
}

/// The last check before anything moves.
///
/// Something may only be removed when it matches one of the approved places for its group, isn't on the list of
/// things LowTide never touches, isn't in a folder the person protects, and is still the same item the scan found.
nonisolated struct SafetyGuard: Sendable {
    let places: Places
    /// Folders the person added under "Never touch".
    var protected: [String] = []

    /// Never removed, whatever a list says. This covers the folder, everything in it, and any folder that contains it.
    static let never: [String] = [
        "/System", "/bin", "/sbin", "/usr/bin", "/usr/lib", "/usr/libexec", "/usr/sbin", "/usr/share", "/private/etc", "/private/var/db", "/Library/Apple",
        "~/Library/Accounts", "~/Library/Application Support/AddressBook", "~/Library/Application Support/com.apple.TCC", "~/Library/Application Support/MobileSync",
        "~/Library/Calendars", "~/Library/CloudStorage", "~/Library/Contacts", "~/Library/HomeKit", "~/Library/IdentityServices", "~/Library/Keychains",
        "~/Library/Mail", "~/Library/Messages", "~/Library/Mobile Documents", "~/Library/Passes", "~/Library/Photos", "~/Library/Preferences/com.apple.finder.plist",
        "~/Library/Reminders", "~/Library/Safari/Bookmarks.plist", "~/Library/Application Support/LowTide",
        "~/.ssh", "~/.gnupg", "~/.aws", "~/.kube", "~/.config", "~/.zshrc", "~/.gitconfig", "~/.gradle/gradle.properties",
    ]

    private static let cloudFolder = "~/Library/Mobile Documents"

    /// Never removed, wherever they are: photo libraries, password vaults and version history.
    static let neverNames = ["*.photoslibrary", "*.photolibrary", "*.aplibrary", "*.keychain", "*.keychain-db", "*.agilekeychain", "*.opvault", "*.kdbx", ".git"]
    private static let neverWords = ["1password", "bitwarden", "dashlane", "lastpass", "keepass", "enpass", "strongbox"]

    init(places: Places, protected: [String] = []) {
        self.places = places
        self.protected = protected.map(places.expand)
    }

    /// - Parameter approved: patterns for this group, such as "~/Library/Caches/*".
    ///   "*" stands for one name or a part of it, and "**" for any number of folders.
    /// - Parameter staysInCloud: true when only this Mac's copy of an iCloud file goes.
    func check(_ target: Target, approved: [String], staysInCloud: Bool = false) throws(Refusal) {
        try checkPlace(target.path, approved: approved, staysInCloud: staysInCloud)

        // The item itself, and every folder on the way to it, must be real and not a link.
        let real = places.real(target.path)
        var info = stat()
        guard lstat(real, &info) == 0 else { throw .missing }
        let kind = info.st_mode & S_IFMT
        guard kind != S_IFLNK else { throw .isLink }
        guard let parent = realpath(real.parentPath, nil) else { throw .missing }
        defer { free(parent) }
        guard String(cString: parent) == real.parentPath else { throw .isLink }

        // Still the item the scan found. Folders like caches may change inside, but must be the same folder.
        guard UInt64(info.st_ino) == target.fileID, (kind == S_IFDIR) == target.isFolder else { throw .changed }
        if !target.isFolder && UInt32(clamping: info.st_mtimespec.tv_sec) != target.modified { throw .changed }

        if let keeper = target.keeper {
            var other = stat()
            guard lstat(places.real(keeper.path), &other) == 0, other.st_mode & S_IFMT == S_IFREG, Target.Keeper(path: keeper.path, other) == keeper,
                  other.st_ino != info.st_ino, other.st_size == info.st_size else { throw .lastCopy }
        }

        var home = stat()
        guard lstat(places.real("~"), &home) == 0, home.st_dev == info.st_dev else { throw .otherDisk }
    }

    /// The part of the check that only looks at the path.
    func checkPlace(_ path: String, approved: [String], staysInCloud: Bool = false) throws(Refusal) {
        let parts = path.split(separator: "/").map(String.init)
        guard path.hasPrefix("/"), !parts.contains(".."), !parts.contains("."), !path.contains("//"), !path.hasSuffix("/") else { throw .notApproved }
        guard approved.contains(where: { Self.matches(path, places.expand($0)) }) else { throw .notApproved }

        // macOS treats "Library" and "library" as the same folder, so capitals don't count here.
        let plain = path.lowercased()
        func overlaps(_ folder: String) -> Bool { plain.isInside(folder.lowercased()) || folder.lowercased().isInside(plain) }
        if Self.never.contains(where: { overlaps(places.expand($0)) && !(staysInCloud && $0 == Self.cloudFolder) }) { throw .neverTouched }
        for part in parts {
            if Self.neverNames.contains(where: { Self.matchesName(part.lowercased(), $0) }) { throw .neverTouched }
            let word = part.lowercased()
            if Self.neverWords.contains(where: word.contains) { throw .neverTouched }
        }
        if protected.contains(where: overlaps) { throw .protectedByYou }
    }

    // MARK: Patterns

    static func matches(_ path: String, _ pattern: String) -> Bool {
        matches(path.split(separator: "/")[...], pattern.split(separator: "/")[...])
    }

    private static func matches(_ path: ArraySlice<Substring>, _ pattern: ArraySlice<Substring>) -> Bool {
        guard let first = pattern.first else { return path.isEmpty }
        if first == "**" {
            if matches(path, pattern.dropFirst()) { return true }
            return !path.isEmpty && matches(path.dropFirst(), pattern)
        }
        guard let name = path.first, matchesName(String(name), String(first)) else { return false }
        return matches(path.dropFirst(), pattern.dropFirst())
    }

    /// Compares one name, where "*" stands for any part of it.
    static func matchesName(_ name: String, _ pattern: String) -> Bool {
        if !pattern.contains("*") { return name == pattern }
        return fnmatch(pattern.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "?", with: "\\?"), name, 0) == 0
    }
}
