import Foundation

/// Whether macOS's own protections are on. LowTide only reads these, and never changes them.
nonisolated struct SecurityCheck: Sendable, Equatable {
    enum Part: String, CaseIterable, Identifiable, Sendable {
        case fileVault = "FileVault", gatekeeper = "Gatekeeper", xProtect = "XProtect", firewall = "Firewall"
        var id: Self { self }

        var what: String {
            switch self {
            case .fileVault: "Encrypts your disk, so nobody can read it without your password."
            case .gatekeeper: "Only lets apps open that Apple checked."
            case .xProtect: "macOS's built-in protection against known malware."
            case .firewall: "Blocks other computers from connecting to yours."
            }
        }

        /// The page in System Settings where it can be turned on.
        var settings: URL {
            let page = switch self {
            case .fileVault: "com.apple.settings.PrivacySecurity.extension?FileVault"
            case .gatekeeper, .xProtect: "com.apple.settings.PrivacySecurity.extension?Security"
            case .firewall: "com.apple.Network-Settings.extension?Firewall"
            }
            return URL(string: "x-apple.systempreferences:" + page)!
        }
    }

    /// True for on, false for off. A part that couldn't be read isn't in here.
    var parts: [Part: Bool] = [:]

    var on: Int { parts.values.filter { $0 }.count }
    var off: [Part] { Part.allCases.filter { parts[$0] == false } }

    static func read(_ tools: Tools = Tools(), places: Places = .thisMac) -> SecurityCheck {
        func ask(_ tool: String, _ arguments: [String], on: String, off: String) -> Bool? {
            guard let text = tools.run(Command(tool: tool, arguments: arguments), 8)?.output.lowercased() else { return nil }
            return text.contains(on) ? true : text.contains(off) ? false : nil
        }
        var check = SecurityCheck()
        check.parts[.fileVault] = ask("/usr/bin/fdesetup", ["status"], on: "filevault is on", off: "filevault is off")
        check.parts[.gatekeeper] = ask("/usr/sbin/spctl", ["--status"], on: "assessments enabled", off: "assessments disabled")
        check.parts[.firewall] = ask("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"], on: "state = 1", off: "state = 0") ?? ask("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"], on: "is enabled", off: "is disabled")
        // XProtect has no switch. It's on when its rules are there.
        check.parts[.xProtect] = ["/Library/Apple/System/Library/CoreServices/XProtect.bundle", "/private/var/protected/xprotect/XProtect.bundle"].contains { FileManager.default.fileExists(atPath: places.real($0)) }
        return check
    }
}

/// Whether macOS lets LowTide see everything (Full Disk Access).
nonisolated enum Access {
    /// Folders macOS always hides from apps without Full Disk Access. There's no official way to ask, so LowTide
    /// tries to open them. None of these makes macOS show a question.
    private static let hidden = ["~/.Trash", "~/Library/Safari", "~/Library/Mail", "~/Library/Messages", "~/Library/Suggestions"]

    static func isFull(_ places: Places) -> Bool {
        let there = hidden.map(places.real).filter { path in
            var info = stat()
            return lstat(path, &info) == 0
        }
        // When macOS refuses even one of them, access isn't full.
        return !there.isEmpty && there.allSatisfy { path in
            guard let folder = opendir(path) else { return false }
            defer { closedir(folder) }
            return readdir(folder) != nil
        }
    }

    /// Folders that make macOS ask a question, or that it hides anyway. They're skipped until access is full.
    static let skipped: [String] = [
        "~/Library/Containers", "~/Library/Group Containers", "~/Library/Daemon Containers", "~/Library/Calendars", "~/Library/Reminders", "~/Library/Contacts", "~/Library/Photos",
        "~/Library/Application Support/AddressBook", "~/Library/Application Support/CallHistoryDB", "~/Library/Application Support/MobileSync", "~/Library/Application Support/com.apple.TCC",
        "~/Library/Safari", "~/Library/Mail", "~/Library/Messages", "~/Library/Suggestions", "~/Library/HomeKit", "~/Library/Cookies", "~/Library/IdentityServices", "~/Library/Metadata/CoreSpotlight",
        "~/Library/PersonalizationPortrait", "~/Library/Biome", "~/Library/Weather", "~/Library/Sharing", "~/Library/Shortcuts", "~/Library/StatusKit", "~/Library/DoNotDisturb", "~/Library/ContainerManager",
        "~/.Trash", "~/Pictures/Photos Library.photoslibrary", "~/Pictures/Photo Booth Library", "~/Music/Music", "~/Movies/TV", "/Volumes",
    ]
}
