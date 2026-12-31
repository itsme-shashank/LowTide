import Foundation
import os

/// Measures every folder on the disk, reading many entries at a time on several threads.
///
/// It only reads names, sizes and dates. It never opens a file, follows a link or leaves the disk it started on.
nonisolated final class DiskScanner: Sendable {
    struct Progress: Sendable, Equatable {
        var items = 0
        var bytes: Int64 = 0
        /// The folder being read right now.
        var place = "/"
        /// True when a folder doesn't open, usually because macOS is asking the person for permission.
        var isHeldUp = false
    }

    let start: String
    let skip: [String: Set<String>]
    let threads: Int
    let now: Date
    /// Files at least this big are remembered one by one.
    static let bigFile: Int64 = 1_000_000
    /// Leaves two cores free, so the Mac stays quick during a scan.
    static let usualThreads = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount - 2))

    private let state: OSAllocatedUnfairLock<(progress: Progress, isCancelled: Bool, opening: [Int: ContinuousClock.Instant])>
    private let open: Opener
    private let patience: Duration

    /// Opens a folder for reading, and returns its number or -1.
    typealias Opener = @Sendable (String) -> Int32
    static let opener: Opener = { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }

    /// - Parameters:
    ///   - start: the real folder that stands for "/". On a Mac this is the data volume.
    ///   - skip: folders to leave closed, so macOS doesn't show a permission question.
    ///   - patience: how long a folder may take to open before the scan counts as held up.
    init(start: String = "/System/Volumes/Data", skip: [String] = [], threads: Int = usualThreads, now: Date = .now, patience: Duration = .seconds(2), open: @escaping Opener = opener) {
        self.start = start
        self.skip = Dictionary(grouping: skip, by: \.parentPath).mapValues { Set($0.map(\.lastPathName)) }
        self.threads = threads
        self.now = now
        self.patience = patience
        self.open = open
        state = OSAllocatedUnfairLock(initialState: (Progress(), false, [:]))
    }

    var progress: Progress {
        state.withLock { state in
            var progress = state.progress
            progress.isHeldUp = state.opening.values.contains { $0.duration(to: .now) > patience }
            return progress
        }
    }
    func cancel() { state.withLock { $0.isCancelled = true } }
    private var isCancelled: Bool { state.withLock { $0.isCancelled } }

    /// Runs the whole scan. Call it from a background thread. Returns nil when cancelled.
    func run() -> DiskTree? {
        let began = ContinuousClock.now
        let work = ScanWork(root: start)
        let group = DispatchGroup()
        for number in 0..<threads {
            group.enter()
            let thread = Thread { [self] in
                // Never download files that are only in iCloud.
                setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
                let reader = FolderReader(now: now) { [self] path in
                    state.withLock { $0.opening[number] = .now }
                    defer { state.withLock { $0.opening[number] = nil } }
                    return open(path)
                }
                while let job = work.next() {
                    if isCancelled { work.stop(); break }
                    let found = reader.read(job, skipping: skip[job.path])
                    work.finish(job, found)
                    state.withLock {
                        $0.progress.items += found.items
                        $0.progress.bytes += found.own.bytes
                        $0.progress.place = job.path
                    }
                }
                group.leave()
            }
            thread.stackSize = 1 << 20
            thread.qualityOfService = Thread.current.qualityOfService == .utility ? .utility : .userInitiated
            thread.start()
        }
        // While macOS asks a question, a thread can't go on until it's answered. Stopping doesn't wait for that.
        while group.wait(timeout: .now() + .milliseconds(50)) == .timedOut { if isCancelled { return nil } }
        if isCancelled { return nil }
        let time = began.duration(to: .now).components
        return work.tree(scanned: now, seconds: Double(time.seconds) + Double(time.attoseconds) / 1e18)
    }
}

// MARK: - Sharing the work

nonisolated private struct ScanJob: Sendable {
    let folder: Int32
    let path: String
    let real: String
}

nonisolated private struct FoundFolder {
    var own = Totals()
    var flags: DiskTree.Flags = []
    var items = 0
    var folders: [(name: String, flags: DiskTree.Flags)] = []
    var files: [FileEntry] = []
}

/// The list of folders still to read, and everything found so far.
nonisolated private final class ScanWork: @unchecked Sendable {
    private let lock = NSCondition()
    private var jobs: [ScanJob]
    private var busy = 0
    private var isStopped = false

    private var parents: [Int32] = [0]
    private var flags: [UInt8] = [0]
    private var own = [Totals()]
    private var nameBytes: [UInt8] = []
    private var nameStarts: [UInt32] = [0, 0]
    private var files: [FileEntry] = []

    init(root: String) { jobs = [ScanJob(folder: 0, path: "/", real: root)] }

    /// Waits for a folder to read. Returns nil when there's nothing left.
    func next() -> ScanJob? {
        lock.lock()
        defer { lock.unlock() }
        while jobs.isEmpty && busy > 0 && !isStopped { lock.wait() }
        guard !isStopped, let job = jobs.popLast() else { return nil }
        busy += 1
        return job
    }

    func stop() {
        lock.lock()
        isStopped = true
        lock.broadcast()
        lock.unlock()
    }

    func finish(_ job: ScanJob, _ found: FoundFolder) {
        // Build the new paths before taking the lock.
        let paths = found.folders.map { (job.path.adding($0.name), job.real.adding($0.name)) }
        lock.lock()
        defer { lock.unlock() }
        own[Int(job.folder)] = found.own
        flags[Int(job.folder)] |= found.flags.rawValue
        for (folder, path) in zip(found.folders, paths) {
            let index = Int32(parents.count)
            parents.append(job.folder)
            flags.append(folder.flags.rawValue)
            own.append(Totals())
            nameBytes.append(contentsOf: folder.name.utf8)
            nameStarts.append(UInt32(nameBytes.count))
            if folder.flags.isEmpty { jobs.append(ScanJob(folder: index, path: path.0, real: path.1)) }
        }
        for var file in found.files {
            file.folder = Int(job.folder)
            files.append(file)
        }
        busy -= 1
        if !jobs.isEmpty || busy == 0 { lock.broadcast() }
    }

    func tree(scanned: Date, seconds: Double) -> DiskTree {
        DiskTree(scanned: scanned, seconds: seconds, parents: parents, flags: flags, own: own, nameBytes: nameBytes, nameStarts: nameStarts, files: files)
    }
}

// MARK: - Reading one folder

nonisolated private final class FolderReader {
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: 256 * 1024, alignment: 16)
    private let yearAgo: UInt32
    private let monthAgo: UInt32
    private let quarterAgo: UInt32
    private var request = attrlist()
    private let open: DiskScanner.Opener

    init(now: Date, open: @escaping DiskScanner.Opener) {
        self.open = open
        yearAgo = now.addingTimeInterval(-365 * 86_400).stamp
        quarterAgo = now.addingTimeInterval(-90 * 86_400).stamp
        monthAgo = now.addingTimeInterval(-30 * 86_400).stamp
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME)
            | attrgroup_t(ATTR_CMN_ACCTIME) | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_ADDEDTIME)
        request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT)
    }

    deinit { buffer.deallocate() }

    func read(_ job: ScanJob, skipping: Set<String>?) -> FoundFolder {
        var found = FoundFolder()
        let fd = open(job.real)
        guard fd >= 0 else {
            found.flags = .refused
            return found
        }
        defer { close(fd) }

        while true {
            let count = getattrlistbulk(fd, &request, buffer, 256 * 1024, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count == 0 { return found }
            if count < 0 {
                if errno == EINTR { continue }
                found.flags = .refused
                return found
            }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                add(entry, to: &found, job: job, fd: fd, skipping: skipping)
                entry += Int(entry.loadUnaligned(as: UInt32.self))
            }
        }
    }

    private func add(_ entry: UnsafeRawPointer, to found: inout FoundFolder, job: ScanJob, fd: Int32, skipping: Set<String>?) {
        var at = entry + 4
        let given = at.loadUnaligned(as: attribute_set_t.self)
        at += MemoryLayout<attribute_set_t>.size

        // Values arrive packed together, in the order of their flags.
        func take<T>(_ type: T.Type, if isThere: Bool) -> T? {
            guard isThere else { return nil }
            defer { at += MemoryLayout<T>.size }
            return at.loadUnaligned(as: type)
        }
        func common(_ flag: Int32) -> Bool { given.commonattr & attrgroup_t(bitPattern: flag) != 0 }
        func stamp(_ time: timespec?) -> UInt32 { UInt32(clamping: time?.tv_sec ?? 0) }

        let nameAt = at
        guard let nameInfo = take(attrreference_t.self, if: common(ATTR_CMN_NAME)) else { return }
        let name = (nameAt + Int(nameInfo.attr_dataoffset)).assumingMemoryBound(to: UInt8.self)
        let kind = take(UInt32.self, if: common(ATTR_CMN_OBJTYPE)) ?? 0
        let modified = stamp(take(timespec.self, if: common(ATTR_CMN_MODTIME)))
        let read = stamp(take(timespec.self, if: common(ATTR_CMN_ACCTIME)))
        let flags = take(UInt32.self, if: common(ATTR_CMN_FLAGS)) ?? 0
        let id = take(UInt64.self, if: common(ATTR_CMN_FILEID)) ?? 0
        let added = stamp(take(timespec.self, if: common(ATTR_CMN_ADDEDTIME)))
        let isInCloud = flags & UInt32(SF_DATALESS) != 0
        found.items += 1

        if kind == VDIR.rawValue {
            let mount = take(UInt32.self, if: given.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0) ?? 0
            if mount & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0 { return }
            let text = String(cString: name)
            let isSkipped = skipping?.contains(text) ?? false
            found.folders.append((text, isInCloud ? .inCloud : isSkipped ? .skipped : []))
            return
        }

        let links = take(UInt32.self, if: given.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0) ?? 1
        let size = take(Int64.self, if: given.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0) ?? 0
        let copies = take(UInt32.self, if: given.forkattr & attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT) != 0) ?? 1
        // Links and copies that share space each carry an equal part, so the sum is right however the disk is split up.
        let sharing = max(links, 1) * max(copies, 1)
        let bytes = size / Int64(sharing)

        var opened = max(read, modified), isForgotten = max(opened, added) < yearAgo
        if size >= DiskScanner.bigFile {
            let recorded = lastUsed(name, in: fd, job)
            opened = recorded == 0 ? opened : max(recorded, modified)
            // A file that moved here lately still counts as forgotten if macOS knows it wasn't opened.
            isForgotten = recorded > 0 ? max(opened, read) < yearAgo : isForgotten
            found.files.append(FileEntry(
                folder: 0, name: String(cString: name), bytes: size, fileID: id,
                opened: recorded == 0 && read <= modified ? 0 : max(recorded, read), modified: modified, added: added, counted: bytes, isForgotten: isForgotten
            ))
        }
        found.own += Totals(
            bytes: bytes, shared: sharing > 1 ? bytes : 0, forgotten: isForgotten ? bytes : 0,
            month: added >= monthAgo ? bytes : 0, quarter: added >= quarterAgo ? bytes : 0, year: added >= yearAgo ? bytes : 0,
            files: 1, newest: max(opened, added)
        )
    }

    /// When Finder or an app last opened the file. macOS keeps this next to the file, because reading a file
    /// doesn't always update its "last read" date.
    private func lastUsed(_ name: UnsafePointer<UInt8>, in fd: Int32, _ job: ScanJob) -> UInt32 {
        var value: (Int64, Int64) = (0, 0)
        let path = job.real.adding(String(cString: name))
        let size = getxattr(path, "com.apple.lastuseddate#PS", &value, 16, 0, XATTR_NOFOLLOW)
        return size == 16 ? UInt32(clamping: value.0) : 0
    }
}
