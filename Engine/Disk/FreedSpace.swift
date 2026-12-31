import Foundation
import os

/// Works out how much space really comes back when files and folders go.
///
/// Some files share their space: copies made in Finder, and packages that pnpm, uv or Bun lend to projects.
/// That space only comes back when the last file that uses it goes.
nonisolated enum FreedSpace {
    /// - Parameter paths: the real locations of files and folders that would all go together.
    static func measure(_ paths: [String]) -> Int64 {
        // Never download files that are only in iCloud.
        let policy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, max(policy, IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT)) }

        let reader = SharingReader()
        var folders = paths.filter { reader.add($0) }
        while let folder = folders.popLast() { folders += reader.addContents(of: folder) }
        return reader.sum
    }
}

/// Reads sizes, and who shares them.
nonisolated private final class SharingReader {
    private struct Shared { let file: UInt64, links: Int, copy: UInt64, copies: Int, size: Int64, own: Int64 }

    private var alone: Int64 = 0
    private var shared: [Shared] = []
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: 256 * 1024, alignment: 16)
    private var request = attrlist()

    init() {
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
        request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID) | attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
    }

    deinit { buffer.deallocate() }

    /// Shared space counts when everything that uses it goes. Otherwise only the part a file has to itself does.
    var sum: Int64 {
        var links: [UInt64: Int] = [:], copies: [UInt64: Set<UInt64>] = [:]
        for one in shared {
            links[one.file, default: 0] += 1
            copies[one.copy, default: []].insert(one.file)
        }
        return shared.reduce(alone) { sum, one in
            guard links[one.file] == one.links else { return sum }
            let isWhole = one.copies > 1 && copies[one.copy]?.count == one.copies
            return sum + (isWhole ? one.size / Int64(one.copies) : one.own) / Int64(one.links)
        }
    }

    /// Counts a file. Returns true for a folder, which still has to be read.
    func add(_ path: String) -> Bool {
        guard getattrlist(path, &request, buffer, 256 * 1024, UInt32(FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW)) == 0 else { return false }
        return add(UnsafeRawPointer(buffer)) != nil
    }

    /// Counts the files in a folder, and returns the folders in it.
    func addContents(of folder: String) -> [String] {
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var folders: [String] = []
        while true {
            let count = getattrlistbulk(fd, &request, buffer, 256 * 1024, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { return folders }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                if let name = add(entry) { folders.append(folder.adding(name)) }
                entry += Int(entry.loadUnaligned(as: UInt32.self))
            }
        }
    }

    /// Counts one entry if it's a file. Returns the name if it's a folder on this disk.
    private func add(_ entry: UnsafeRawPointer) -> String? {
        var at = entry + 4
        let given = at.loadUnaligned(as: attribute_set_t.self)
        at += MemoryLayout<attribute_set_t>.size

        // Values arrive packed together, in the order of their flags.
        func take<T>(_ type: T.Type, if isThere: Bool) -> T? {
            guard isThere else { return nil }
            defer { at += MemoryLayout<T>.size }
            return at.loadUnaligned(as: type)
        }
        func extra(_ flag: Int32) -> Bool { given.forkattr & attrgroup_t(flag) != 0 }

        let nameAt = at
        guard let name = take(attrreference_t.self, if: given.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0) else { return nil }
        let kind = take(UInt32.self, if: given.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0) ?? 0
        let file = take(UInt64.self, if: given.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0) ?? 0
        if kind == VDIR.rawValue {
            let mount = take(UInt32.self, if: given.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0) ?? 0
            if mount & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 { return nil }
            return String(cString: (nameAt + Int(name.attr_dataoffset)).assumingMemoryBound(to: UInt8.self))
        }
        let links = Int(take(UInt32.self, if: given.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0) ?? 1)
        let size = take(Int64.self, if: given.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0) ?? 0
        let own = take(Int64.self, if: extra(ATTR_CMNEXT_PRIVATESIZE)) ?? size
        let copy = take(UInt64.self, if: extra(ATTR_CMNEXT_CLONEID)) ?? 0
        let copies = Int(take(UInt32.self, if: extra(ATTR_CMNEXT_CLONE_REFCNT)) ?? 1)
        if links <= 1 && copies <= 1 { alone += min(own, size) } else { shared.append(Shared(file: file, links: max(1, links), copy: copy, copies: max(1, copies), size: size, own: min(own, size))) }
        return nil
    }
}

/// Remembers measured sets for as long as a scan is in use, so the lists can be made again without reading them twice.
nonisolated final class FreedSpaces: Sendable {
    private let known = OSAllocatedUnfairLock(initialState: [[String]: Int64]())

    func measure(_ paths: [String]) -> Int64 {
        if let bytes = known.withLock({ $0[paths] }) { return bytes }
        let bytes = FreedSpace.measure(paths)
        known.withLock { $0[paths] = bytes }
        return bytes
    }
}
