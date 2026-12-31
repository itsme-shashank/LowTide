import Foundation

/// A pretend Mac in a temporary folder, with its own home folder, apps and Trash.
/// Everything the tests scan, clean or put back happens in here, never on the real Mac.
nonisolated final class FakeMac: Sendable {
    let folder: URL
    let places: Places

    /// A new folder of its own in the temporary folder.
    static var newFolder: URL {
        // The real path, because /tmp itself is a link and LowTide refuses to follow links.
        let base = URL(fileURLWithPath: realpath(NSTemporaryDirectory(), nil).map { String(cString: $0) } ?? NSTemporaryDirectory())
        return base.appendingPathComponent("LowTide tests/\(UUID().uuidString)")
    }

    init(in folder: URL = newFolder) throws {
        self.folder = folder
        places = Places(root: folder.path, home: "/Users/tester")
        for path in ["~/Library/Caches", "~/Downloads", "~/Documents", "/Applications", "/Library", "/System/Library"] { try make(path) }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func make(_ path: String) throws {
        try FileManager.default.createDirectory(at: places.url(path), withIntermediateDirectories: true)
    }

    /// Writes a file, and sets when it was changed, opened and added.
    @discardableResult
    func file(_ path: String, kb: Int = 4, text: String? = nil, changed: Double = 0, opened: Double? = nil, added: Double? = nil, lastUsed: Double? = nil) throws -> String {
        try make(places.expand(path).parentPath)
        let real = places.real(path)
        // Different contents for every file, so only copies made on purpose are duplicates.
        var data = text.map { Data($0.utf8) } ?? Data(repeating: 7, count: kb * 1000)
        if text == nil { data.replaceSubrange(0..<min(36, data.count), with: Data(UUID().uuidString.utf8).prefix(min(36, data.count))) }
        try data.write(to: URL(fileURLWithPath: real))
        if let lastUsed {
            var value: (Int64, Int64) = (Int64(Date.now.timeIntervalSince1970 - lastUsed * 86_400), 0)
            setxattr(real, "com.apple.lastuseddate#PS", &value, 16, 0, 0)
        }
        age(path, changed: changed, opened: opened ?? changed, added: added ?? changed)
        return places.expand(path)
    }

    func age(_ path: String, changed: Double, opened: Double, added: Double) {
        let real = places.real(path), now = Date.now.timeIntervalSince1970
        func time(_ days: Double) -> timespec { timespec(tv_sec: Int(now - days * 86_400), tv_nsec: 0) }
        var dates = (time(changed), time(opened), time(added))
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ACCTIME) | attrgroup_t(ATTR_CMN_ADDEDTIME)
        setattrlist(real, &request, &dates, MemoryLayout.size(ofValue: dates), 0)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: places.real(path)) }

    func scan(skip: [String] = []) -> DiskTree {
        DiskScanner(start: folder.path, skip: skip.map(places.expand), threads: 4).run()!
    }

    /// Every file and folder with its size, to compare before and after.
    func listing(of path: String = "/") -> [String] {
        let base = places.real(path)
        guard let all = FileManager.default.enumerator(atPath: base) else { return [] }
        return all.compactMap { $0 as? String }.map { name in
            var info = stat()
            lstat(base + "/" + name, &info)
            return "\(name) \(info.st_mode & S_IFMT == S_IFDIR ? 0 : info.st_size) \(info.st_ino)"
        }.sorted()
    }
}
