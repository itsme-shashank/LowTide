import Foundation

/// Where things are on this Mac.
///
/// The rest of the engine uses paths that start with "/" or "~", and asks `Places` for the real location.
/// Tests point `root` at a pretend Mac in a temporary folder, so they never see real files.
nonisolated struct Places: Sendable, Hashable {
    /// What stands in for "/". Empty on a real Mac.
    let root: String
    /// The home folder, as seen from `root`: "/Users/you".
    let home: String

    static let thisMac = Places(root: "", home: FileManager.default.homeDirectoryForCurrentUser.path)

    /// Turns "~/Library" or "/Applications" into a path that starts at `root`.
    func expand(_ short: String) -> String {
        if short == "~" { return home }
        return short.hasPrefix("~/") ? home + short.dropFirst(1) : short
    }

    /// The real location of a path, for opening it.
    func real(_ path: String) -> String { root + expand(path) }
    func url(_ path: String) -> URL { URL(fileURLWithPath: real(path)) }

    /// Turns a real location back into a path that starts at `root`.
    func path(of url: URL) -> String { String(url.path.dropFirst(root.count)) }

    /// How a path is shown to people: "~/Downloads".
    func short(_ path: String) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// LowTide's own files.
    var support: URL { url("~/Library/Application Support/LowTide") }
}

nonisolated extension String {
    /// True for the folder itself and everything below it.
    func isInside(_ folder: String) -> Bool {
        self == folder || hasPrefix(folder == "/" ? "/" : folder + "/")
    }
    var lastPathName: String { (self as NSString).lastPathComponent }
    var parentPath: String { (self as NSString).deletingLastPathComponent }
    var fileExtension: String { (self as NSString).pathExtension.lowercased() }
    func adding(_ name: String) -> String { self == "/" ? "/" + name : self + "/" + name }
}

nonisolated extension FileManager {
    /// The path of everything below a folder. Empty when the folder isn't there.
    func names(below path: String) -> [String] {
        enumerator(atPath: path)?.compactMap { $0 as? String } ?? []
    }
    /// What sits directly in a folder. Empty when the folder isn't there or can't be read.
    func names(in path: String) -> [String] {
        (try? contentsOfDirectory(atPath: path)) ?? []
    }
}
