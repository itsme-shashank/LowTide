import CryptoKit
import Foundation

/// Finds files with exactly the same contents.
///
/// Files are first matched by size, then by their first and last part, and only then read completely.
/// One copy of every set always stays.
nonisolated enum Duplicates {
    static let smallest: Int64 = 1_000_000

    static func group(places: Places) -> JunkGroup {
        JunkGroup(
            id: "duplicates", name: "Duplicates", symbol: "square.on.square", hue: .violet,
            what: "Files with exactly the same contents. One copy is always kept.",
            after: "The extra copies go. Sizes show the space you really get back.",
            safety: .canPutBack, places: MapBuilder.personalPlaces(places)
        )
    }

    private struct Copy { let path: String; let size: Int64; let info: stat; let added: UInt32 }

    static func find(_ mac: Mac, protected: [String] = [], isCancelled: () -> Bool = { false }) -> JunkGroup? {
        var group = group(places: mac.places)
        let guardian = SafetyGuard(places: mac.places, protected: protected)
        var bySize: [Int64: [Copy]] = [:]
        for file in mac.personalFiles() {
            var info = stat()
            guard lstat(mac.places.real(file.path), &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= smallest else { continue }
            bySize[Int64(info.st_size), default: []].append(Copy(path: file.path, size: Int64(info.st_size), info: info, added: file.entry.added))
        }

        var sets: [[Copy]] = []
        for copies in bySize.values where copies.count > 1 {
            for alike in Dictionary(grouping: copies, by: { edges(mac.places.real($0.path), size: $0.size) }) where alike.key != nil && alike.value.count > 1 {
                for same in Dictionary(grouping: alike.value, by: { isCancelled() ? nil : contents(mac.places.real($0.path)) }) where same.key != nil {
                    // Two names for one file on disk aren't copies.
                    var seen = Set<UInt64>()
                    let files = same.value.sorted { $0.path < $1.path }.filter { seen.insert(UInt64($0.info.st_ino)).inserted }
                    if files.count > 1 { sets.append(files) }
                }
            }
        }
        if isCancelled() { return nil }

        var small: [Target] = [], smallCount = 0
        for copies in sets {
            let ranked = copies.sorted { rank($0, mac) < rank($1, mac) }, stays = ranked[0]
            let keeper = Target.Keeper(path: stays.path, stays.info)
            let extras = ranked.dropFirst().compactMap { copy -> Target? in
                // Finder makes copies that share their space, and removing those frees next to nothing.
                let frees = FreedSpace.measure([mac.places.real(copy.path)])
                guard frees >= smallest, (try? guardian.checkPlace(copy.path, approved: group.places)) != nil else { return nil }
                var target = Target(copy.path, bytes: frees, in: mac.places)
                target?.keeper = keeper
                return target
            }
            guard !extras.isEmpty else { continue }
            let bytes = extras.reduce(0) { $0 + $1.bytes }
            if bytes < 50_000_000 || group.items.count >= 60 { small += extras; smallCount += 1; continue }
            let folder = mac.places.short(stays.path.parentPath).replacing(/^~\/?/, with: "")
            if let item = mac.item("duplicates/\(stays.path)", stays.path.lastPathName, "\(count(copies.count, "copy", "copies")). The one in \(folder.isEmpty ? "your home folder" : folder) stays.", extras) { group.items.append(item) }
        }
        group.items.sort { $0.bytes > $1.bytes }
        if let item = mac.item("duplicates/small", count(smallCount, "more set"), "Small files", small) { group.items.append(item) }
        return group
    }

    /// The best copy to keep comes first: filed away rather than in Downloads, without "copy" in its name, and oldest.
    private static func rank(_ copy: Copy, _ mac: Mac) -> (Int, Int, UInt32, Int, String) {
        let short = mac.places.short(copy.path), name = (copy.path.lastPathName as NSString).deletingPathExtension.lowercased()
        let isTemporary = short.hasPrefix("~/Downloads/") || short.hasPrefix("~/Desktop/")
        let isCopy = name.contains(" copy") || name.wholeMatch(of: /.*(\(\d+\)| \d)/) != nil
        return (isTemporary ? 1 : 0, isCopy ? 1 : 0, copy.added, copy.path.count, copy.path)
    }

    /// A quick look at the first and last 64 KB.
    private static func edges(_ path: String, size: Int64) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        guard let first = try? file.read(upToCount: 65_536), !first.isEmpty else { return nil }
        hash.update(data: first)
        if size > 131_072 {
            guard (try? file.seek(toOffset: UInt64(size) - 65_536)) != nil, let last = try? file.read(upToCount: 65_536) else { return nil }
            hash.update(data: last)
        }
        return Data(hash.finalize())
    }

    private static func contents(_ path: String) -> Data? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        // Leaves the Mac's file cache to the apps that need it.
        _ = fcntl(file.fileDescriptor, F_NOCACHE, 1)
        var hash = SHA256()
        do {
            while try autoreleasepool(invoking: {
                guard let part = try file.read(upToCount: 1 << 20), !part.isEmpty else { return false }
                hash.update(data: part)
                return true
            }) {}
        } catch { return nil }
        return Data(hash.finalize())
    }
}
