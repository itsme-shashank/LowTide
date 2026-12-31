import Foundation

/// A large file, or a folder that Finder shows as one, in someone's own folders.
nonisolated struct BigFile: Identifiable, Sendable, Hashable {
    let id: String
    let name: String
    let kind: FileKind
    let bytes: Int64
    /// What comes back when it goes. That's less when a copy shares its space.
    let frees: Int64
    /// When it was last opened, or last changed if macOS has no record of it being opened.
    let last: Date
    let isOpenedDateKnown: Bool
    /// The folder it's in, such as "Downloads/Old".
    let folder: String

    var gb: Double { Double(bytes) / 1e9 }
    var kindName: String { kind.rawValue }
    var sharesSpace: Bool { frees < bytes / 10 * 9 }
    func daysAgo(_ now: Date = .now) -> Int { max(0, Int(now.timeIntervalSince(last)) / 86_400) }
}

nonisolated enum BigFiles {
    static let smallest: Int64 = 50_000_000

    /// Looks only in folders people put things in themselves. The Library, hidden folders and photo libraries are left out.
    static func find(_ mac: Mac, atLeast smallest: Int64 = smallest, protected: [String] = []) -> [BigFile] {
        guard let home = mac.folder("~") else { return [] }
        let guardian = SafetyGuard(places: mac.places, protected: protected), allowed = MapBuilder.personalPlaces(mac.places)
        var found: [BigFile] = []
        func add(_ path: String, _ bytes: Int64, _ opened: UInt32, _ changed: UInt32, sharesSpace: Bool) {
            guard bytes >= smallest, (try? guardian.checkPlace(path, approved: allowed)) != nil, let last = Date(stamp: max(opened, changed)) else { return }
            let folder = mac.places.short(path.parentPath), frees = sharesSpace ? mac.freed.measure([mac.places.real(path)]) : bytes
            found.append(BigFile(id: path, name: path.lastPathName, kind: .of(path.lastPathName), bytes: bytes, frees: min(frees, bytes), last: last, isOpenedDateKnown: opened > 0, folder: folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder))
        }
        mac.tree.walk(home) { index in
            let name = mac.tree.name(index)
            if index != home {
                if name.hasPrefix(".") || (mac.tree.parent(index) == home && ["Library", "Applications"].contains(name)) { return false }
                let totals = mac.tree.totals[index]
                // A folder with shared files looks smaller than the files in it.
                if totals.bytes < smallest && totals.shared == 0 { return false }
                if mac.places.isPackage(name) {
                    if name.fileExtension != "app" { add(mac.tree.path(index), totals.bytes, 0, totals.newest, sharesSpace: totals.shared * 50 > totals.bytes) }
                    return false
                }
            }
            for file in mac.tree.files(in: index) where file.bytes >= smallest { add(mac.tree.path(file), file.bytes, file.opened, file.modified, sharesSpace: file.sharesSpace) }
            return true
        }
        return found.sorted { $0.bytes > $1.bytes }
    }
}
