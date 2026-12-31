import Foundation

nonisolated protocol TrashCan: Sendable {
    /// Moves an item to the Trash and returns where it ended up.
    func put(_ item: URL) throws -> URL
    /// Moves an item back when LowTide isn't allowed to do that itself.
    func takeOut(_ item: URL, to place: URL) throws
}

nonisolated extension TrashCan {
    func takeOut(_ item: URL, to place: URL) throws { throw CocoaError(.fileWriteNoPermission) }
}

/// The Trash in the Dock.
nonisolated struct SystemTrash: TrashCan {
    var tools = Tools()
    var move: @Sendable (URL) throws -> URL = { item in
        var place: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &place)
        return (place as URL?) ?? item
    }

    func put(_ item: URL) throws -> URL {
        do { return try move(item) } catch CocoaError.fileWriteNoPermission where item.pathExtension == "app" {
            // Apps from the App Store belong to macOS. Finder may move them, after asking for the password.
            let trashed = try askFinder("POSIX path of ((delete (POSIX file (item 1 of argv) as alias)) as alias)", item.path)
            return URL(fileURLWithPath: trashed.hasSuffix("/") ? String(trashed.dropLast()) : trashed)
        }
    }

    func takeOut(_ item: URL, to place: URL) throws {
        // Finder keeps the name an item has in the Trash, so this only works when that didn't change.
        guard item.pathExtension == "app", item.lastPathComponent == place.lastPathComponent else { throw CocoaError(.fileWriteNoPermission) }
        _ = try askFinder("POSIX path of ((move (POSIX file (item 1 of argv) as alias) to (POSIX file (item 2 of argv) as alias)) as alias)", item.path, place.deletingLastPathComponent().path)
    }

    /// Runs one line in Finder. The paths are handed over separately, so nothing in a name can change what it does.
    private func askFinder(_ line: String, _ paths: String...) throws -> String {
        let script = ["on run argv", "with timeout of 600 seconds", "tell application \"Finder\" to return \(line)", "end timeout", "end run"]
        let answer = tools.run(Command(tool: "/usr/bin/osascript", arguments: script.flatMap { ["-e", $0] } + paths), 620)
        guard let answer, answer.isFine else {
            // -128 is what macOS says when someone presses Cancel.
            throw CocoaError(answer?.output.contains("-128") == true ? .userCancelled : .fileWriteNoPermission)
        }
        return answer.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Things to remove, with the places their group is allowed to clean.
nonisolated struct Batch: Sendable {
    var targets: [Target]
    var approved: [String]
}

/// The only part of LowTide that moves or removes files.
///
/// Everything goes through `SafetyGuard` one item at a time, right before it moves. A cleanup becomes one folder
/// in the Trash that mirrors where things came from, so it can be undone, even after a crash halfway.
actor Cleaner {
    let places: Places
    private let trashCan: any TrashCan
    private let ledger: Ledger
    private let isOpen: @Sendable (String) -> Bool
    private(set) var records: [CleanupRecord]

    // File work can take a while, so it gets its own queue.
    private let queue = DispatchSerialQueue(label: "LowTide cleaner", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    static let daysToKeep = 7.0
    private static let note = "About this folder.txt"
    private static let list = ".lowtide.json"
    private static let replaced = "Replaced by the older version"

    /// - Parameter isOpen: says whether the app with this bundle ID is running.
    init(places: Places, trashCan: any TrashCan = SystemTrash(), isOpen: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.places = places
        self.trashCan = trashCan
        self.isOpen = isOpen
        ledger = Ledger(places: places)
        records = ledger.load()
    }

    private nonisolated var stagingFolder: URL { places.support.appendingPathComponent("Cleanups") }

    // MARK: Cleaning

    /// Moves everything into one folder in the Trash, or removes it for good when `keep` is false.
    /// Returns nil when there was nothing to move.
    func clean(title: String, parts: [String], batches: [Batch], protected: [String], keep: Bool, now: Date = .now, progress: @Sendable (Double) -> Void = { _ in }) -> CleanupRecord? {
        let guardian = SafetyGuard(places: places, protected: protected)
        let all = batches.flatMap { batch in batch.targets.map { ($0, batch.approved) } }
        guard !all.isEmpty else { return nil }

        var record = CleanupRecord(date: now, title: title, estimated: all.reduce(0) { $0 + $1.0.bytes }, bytes: 0, itemCount: 0, parts: parts, state: .waiting(until: now.addingTimeInterval(Self.daysToKeep * 86_400)))
        let folder = makeStagingFolder(now)
        var hasRoom = true
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            record.items = all.map { item(for: $0.0, in: folder) }
            // Written first, so a crash halfway can still be undone.
            try write(record, in: folder)
        } catch {
            clearUp(folder.path)
            hasRoom = false
            if keep || !Self.isDiskFull(error) {
                record.items = []
                record.skipped = all.map { .init(path: $0.0.path, why: Self.isDiskFull(error) ? .diskFull : .failed(error.localizedDescription)) }
                record.state = .freed
                return record
            }
        }

        var moved: [CleanupRecord.Item] = [], gone: [Target] = []
        for (index, (target, approved)) in all.enumerated() {
            do throws(Refusal) {
                if let app = target.app, isOpen(app) { throw .inUse }
                try guardian.check(target, approved: approved)
                let item = item(for: target, in: folder), real = places.real(target.path)
                do throws(Refusal) {
                    guard hasRoom else { throw .diskFull }
                    try move(real, to: item.now ?? "")
                    moved.append(item)
                } catch .diskFull where !keep {
                    // Nothing can move on a disk that's completely full, but things that go for good can go from where they are.
                    remove(real)
                    if fileID(of: real) != nil { throw .diskFull }
                    gone.append(target)
                }
            } catch {
                if error != .missing { record.skipped.append(.init(path: target.path, why: error)) }
            }
            progress(Double(index + 1) / Double(all.count) * (keep ? 0.9 : 0.3))
        }

        // Measure what really moved. This is what the receipt shows.
        let measured = moved.isEmpty ? nil : DiskScanner(start: folder.path).run()
        for index in moved.indices {
            let inside = String((moved[index].now ?? "").dropFirst(folder.path.count))
            if let bytes = measured?.totals(at: inside)?.bytes ?? size(ofFile: moved[index].now) { moved[index].bytes = bytes }
        }
        // Space that is shared with files elsewhere doesn't come back.
        if let measured, measured.totals[0].shared > 0 {
            let part = Double(FreedSpace.measure(moved.compactMap(\.now))) / Double(max(1, moved.reduce(0) { $0 + $1.bytes }))
            for index in moved.indices { moved[index].bytes = Int64(Double(moved[index].bytes) * part) }
        }
        record.items = moved
        record.bytes = moved.reduce(0) { $0 + $1.bytes } + gone.reduce(0) { $0 + $1.bytes }
        record.itemCount = Int(measured?.totals[0].files ?? 1) - 1 + gone.count

        if moved.isEmpty && gone.isEmpty {
            clearUp(folder.path)
            record.state = .freed
            return record.skipped.isEmpty ? nil : record
        }
        if keep {
            do {
                try writeNote(in: folder, date: now)
                try write(record, in: folder)
                settle(&record, in: try trashCan.put(folder))
            } catch {
                // Couldn't use the Trash, so nothing should stay hidden in LowTide's folder.
                let left = bringBack(&record)
                record.skipped += moved.filter { item in !left.contains(item) }.map { .init(path: $0.from, why: .failed(error.localizedDescription)) }
                record.items = left
                record.bytes = left.reduce(0) { $0 + $1.bytes }
                record.itemCount = left.count
                if left.isEmpty {
                    clearUp(folder.path)
                    record.state = .freed
                    return record
                }
                // What can't go back right now, because its app was just opened, waits here instead of in the Trash.
                record.folder = folder.path
                record.folderID = fileID(of: folder.path)
            }
        } else {
            remove(folder.path) { progress(0.3 + $0 * 0.7) }
            record.items = []
            record.state = .freed
            record.freed = now
        }
        progress(1)
        add(record)
        return record
    }

    /// Moves files or folders the person picked themselves. Each one keeps its own name in the Trash.
    func trash(title: String, parts: [String], batch: Batch, protected: [String], now: Date = .now) -> CleanupRecord? {
        let guardian = SafetyGuard(places: places, protected: protected)
        var record = CleanupRecord(date: now, title: title, estimated: batch.targets.reduce(0) { $0 + $1.bytes }, bytes: 0, itemCount: 0, parts: parts, state: .waiting(until: now.addingTimeInterval(Self.daysToKeep * 86_400)))
        for target in batch.targets {
            do throws(Refusal) {
                if let app = target.app, isOpen(app) { throw .inUse }
                try guardian.check(target, approved: batch.approved)
                let place: URL
                do { place = try trashCan.put(places.url(target.path)) } catch { throw Self.refusal(for: error) }
                record.items.append(.init(from: target.path, now: place.path, bytes: target.bytes, fileID: target.fileID, app: target.app))
            } catch {
                record.skipped.append(.init(path: target.path, why: error))
            }
        }
        record.bytes = record.items.reduce(0) { $0 + $1.bytes }
        record.itemCount = record.items.count
        if record.items.isEmpty {
            record.state = .freed
            return record.skipped.isEmpty ? nil : record
        }
        add(record)
        return record
    }

    /// Removes an app and what it stored. The app goes first: if macOS or the person says no to that, nothing else moves.
    /// - Parameter keepsData: only the app and its caches go, so it finds its settings and documents when it's installed again.
    func uninstall(_ app: InstalledApp, keepsData: Bool = false, protected: [String], now: Date = .now) -> CleanupRecord? {
        guard let target = app.app, var record = trash(title: app.name, parts: ["App \(app.appBytes.sizeText)"], batch: Batch(targets: [target], approved: AppFiles.approvedApps), protected: protected, now: now) else { return nil }
        guard !record.items.isEmpty else { return record }
        let files = [Batch(targets: keepsData ? [] : app.data, approved: AppFiles.approvedData), Batch(targets: app.caches + (keepsData ? app.innerCaches : []), approved: Everyday.cachePlaces)]
        guard let rest = clean(title: app.name, parts: [], batches: files, protected: protected, keep: true, now: now) else { return record }

        // One line in History for both.
        records.removeAll { $0.id == record.id || $0.id == rest.id }
        record.estimated += rest.estimated
        record.bytes += rest.bytes
        record.itemCount += rest.itemCount
        record.items += rest.items
        record.skipped += rest.skipped
        record.folder = rest.folder
        record.folderID = rest.folderID
        if app.dataBytes > 0 { record.parts.append(keepsData ? "its data stays" : "data \(app.dataBytes.sizeText)") }
        if app.cacheBytes > 0 { record.parts.append("caches \(app.cacheBytes.sizeText)") }
        add(record)
        return record
    }

    /// Adds a cleanup that another tool did, such as Docker or Xcode removing its own files.
    func note(_ record: CleanupRecord) { add(record) }

    // MARK: Undo

    /// Puts a cleanup back where it came from. Returns the record as it is afterwards.
    func putBack(_ id: CleanupRecord.ID) -> CleanupRecord? {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].isWaiting else { return nil }
        var record = records[index]
        record.skipped = []
        record.replaced = []
        let left = bringBack(&record)
        // Nothing came back when someone emptied the Trash in the meantime.
        let isAnythingBack = left.count + record.skipped.filter { $0.why == .missing }.count < record.items.count
        record.items = left
        if left.isEmpty {
            record.state = isAnythingBack ? .putBack : .freed
            if !isAnythingBack { record.freed = .now }
            if let folder = folder(of: record) { clearUp(folder) }
        }
        records[index] = record
        save()
        return record
    }

    /// Moves items back, and returns the ones that couldn't be.
    private func bringBack(_ record: inout CleanupRecord) -> [CleanupRecord.Item] {
        var left: [CleanupRecord.Item] = []
        for item in record.items {
            guard let now = item.now, fileID(of: now) == item.fileID else {
                record.skipped.append(.init(path: item.from, why: .missing))
                continue
            }
            do throws(Refusal) {
                if let app = item.app, isOpen(app) { throw .inUse }
                if try restore(now, to: item.from, swapWith: record.folder) { record.replaced.append(item.from) }
            } catch {
                record.skipped.append(.init(path: item.from, why: error))
                left.append(item)
            }
        }
        return left
    }

    /// Returns true when a newer version had to make room.
    private func restore(_ now: String, to path: String, swapWith folder: String?) throws(Refusal) -> Bool {
        var home = places.real(path), newer: String?
        // Never move something back through a link that appeared in the meantime.
        do { try FileManager.default.createDirectory(atPath: home.parentPath, withIntermediateDirectories: true) } catch { throw .failed(error.localizedDescription) }
        guard let parent = realpath(home.parentPath, nil) else { throw .missing }
        defer { free(parent) }
        guard String(cString: parent) == home.parentPath else { throw .isLink }

        if fileID(of: home) != nil {
            if let folder {
                // The app made a new one since. Swap them, and leave the newer one in the Trash.
                var place = "\(folder)/\(Self.replaced)\(path)", copy = 2
                while fileID(of: place) != nil { place = "\(folder)/\(Self.replaced)\(path) \(copy)"; copy += 1 }
                try move(home, to: place)
                newer = place
            } else {
                // Someone's own files: keep both.
                let name = home.lastPathName as NSString, ending = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
                var copy = 1
                repeat {
                    home = places.real(path).parentPath + "/" + name.deletingPathExtension + (copy == 1 ? " (put back)" : " (put back \(copy))") + ending
                    copy += 1
                } while fileID(of: home) != nil
            }
        }
        do throws(Refusal) {
            do throws(Refusal) { try move(now, to: home) } catch .needsFinder {
                do { try trashCan.takeOut(URL(fileURLWithPath: now), to: URL(fileURLWithPath: home)) } catch { throw Self.refusal(for: error) }
            }
        } catch {
            // It stays in the Trash, so the newer one keeps its place.
            if let newer { try? move(newer, to: home) }
            throw error
        }
        if let folder, newer != nil {
            let text = "LowTide put older versions of these files back. These are the newer ones.\nLowTide doesn't delete them. If you don't need them, delete this folder."
            try? Data(text.utf8).write(to: URL(fileURLWithPath: "\(folder)/\(Self.replaced)/\(Self.note)"))
        }
        return newer != nil
    }

    // MARK: Freeing space

    /// Removes a waiting cleanup from the Trash for good. Only touches what LowTide itself put there.
    @discardableResult
    func freeNow(_ id: CleanupRecord.ID, now: Date = .now) -> CleanupRecord? {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].isWaiting else { return nil }
        var record = records[index]
        for item in record.items {
            if let place = item.now, fileID(of: place) == item.fileID { remove(place) }
        }
        // Apps from the App Store belong to macOS, so only Finder may delete them.
        record.items = record.items.filter { fileID(of: $0.now ?? "") == $0.fileID }
        if record.items.isEmpty {
            if let folder = folder(of: record) { clearUp(folder) }
            record.folder = nil
            record.state = .freed
            record.freed = now
        } else {
            record.skipped = record.items.map { .init(path: $0.from, why: .needsFinder) }
        }
        records[index] = record
        save()
        return record
    }

    /// Frees cleanups whose 7 days are over, and notices when someone emptied the Trash themselves.
    func tidy(now: Date = .now) -> [CleanupRecord] {
        for (index, record) in records.enumerated() {
            if case .inPhotos(let until) = record.state, until <= now {
                records[index].state = .freed
                records[index].freed = until
                save()
            }
            guard case .waiting(let until) = record.state else { continue }
            let isThere = record.items.contains { fileID(of: $0.now ?? "") == $0.fileID }
            if until <= now || !isThere { freeNow(record.id, now: now) }
        }
        return records
    }

    /// Finishes cleanups that were cut off, for example by a power cut, so they can still be undone.
    func recover() {
        for folder in (try? FileManager.default.contentsOfDirectory(at: stagingFolder, includingPropertiesForKeys: nil)) ?? [] {
            guard var record = read(from: folder), !records.contains(where: { $0.id == record.id }) else { continue }
            record.items = record.items.filter { fileID(of: $0.now ?? "") == $0.fileID }
            if record.items.isEmpty {
                clearUp(folder.path)
                // Anything else in it isn't LowTide's to delete, so it goes where people can find it.
                if fileID(of: folder.path) != nil { _ = try? trashCan.put(folder) }
                continue
            }
            record.bytes = record.items.reduce(0) { $0 + $1.bytes }
            record.itemCount = record.items.count
            guard let place = try? trashCan.put(folder) else { continue }
            settle(&record, in: place)
            add(record)
        }
    }

    // MARK: Details

    private static func isDiskFull(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileWriteOutOfSpace.rawValue || error.domain == NSPOSIXErrorDomain && error.code == ENOSPC
    }

    private static func refusal(for error: any Error) -> Refusal {
        if isDiskFull(error) { return .diskFull }
        let error = error as NSError
        return switch CocoaError.Code(rawValue: error.code) {
        case _ where error.domain != NSCocoaErrorDomain: .failed(error.localizedDescription)
        case .fileWriteNoPermission, .fileReadNoPermission: .needsFinder
        case .userCancelled: .failed("You cancelled it.")
        case .fileNoSuchFile, .fileReadNoSuchFile: .missing
        default: .failed(error.localizedDescription)
        }
    }

    private func add(_ record: CleanupRecord) {
        records.insert(record, at: 0)
        save()
    }

    private func save() { try? ledger.save(records) }

    private nonisolated func makeStagingFolder(_ date: Date) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "LowTide cleanup \(format.string(from: date))"
        var folder = stagingFolder.appendingPathComponent(name), copy = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = stagingFolder.appendingPathComponent("\(name) (\(copy))")
            copy += 1
        }
        return folder
    }

    /// Where a target goes inside the folder: "Home/Library/Caches/…" or "Mac/Applications/…".
    private nonisolated func item(for target: Target, in folder: URL) -> CleanupRecord.Item {
        let inside = target.path.isInside(places.home) ? "/Home" + target.path.dropFirst(places.home.count) : "/Mac" + target.path
        return .init(from: target.path, now: folder.path + inside, bytes: target.bytes, fileID: target.fileID, app: target.app)
    }

    /// Notes where everything is now that the folder itself moved to the Trash.
    private func settle(_ record: inout CleanupRecord, in place: URL) {
        for index in record.items.indices {
            let old = record.items[index].now ?? "", inside = old.range(of: "/LowTide cleanup ").map { old[$0.upperBound...].drop { $0 != "/" } } ?? ""
            record.items[index].now = place.path + inside
        }
        record.folder = place.path
        record.folderID = fileID(of: place.path)
    }

    private nonisolated func move(_ from: String, to place: String) throws(Refusal) {
        do { try FileManager.default.createDirectory(atPath: place.parentPath, withIntermediateDirectories: true) } catch { throw Self.isDiskFull(error) ? .diskFull : .failed(error.localizedDescription) }
        // RENAME_EXCL: never replace something that's already there.
        if renamex_np(from, place, UInt32(RENAME_EXCL)) == 0 { return }
        var problem = errno
        // A read-only folder of our own has to be opened for a moment before it can move.
        var info = stat()
        if problem == EACCES, lstat(from, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFDIR, chmod(from, info.st_mode | S_IRWXU) == 0 {
            problem = renamex_np(from, place, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            chmod(problem == 0 ? place : from, info.st_mode & 0o7777)
        }
        switch problem {
        case 0: break
        case EXDEV: throw .otherDisk
        case ENOENT: throw .missing
        case ENOSPC, EDQUOT: throw .diskFull
        case EACCES, EPERM: throw .needsFinder
        default: throw .failed(String(cString: strerror(problem)))
        }
    }

    private nonisolated func fileID(of path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    private nonisolated func size(ofFile path: String?) -> Int64? {
        var info = stat()
        guard let path, lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int64(info.st_blocks) * 512
    }

    /// Removes something for good. Unlocks it first if needed, because it already left its place.
    private nonisolated func remove(_ path: String, _ progress: (Double) -> Void = { _ in }) {
        let files = FileManager.default
        // One part at a time, so there's something to show for big folders.
        let parts = files.names(in: path)
        for (index, part) in parts.enumerated() {
            removeWhole(path + "/" + part)
            progress(Double(index + 1) / Double(parts.count))
        }
        removeWhole(path)
    }

    private nonisolated func removeWhole(_ path: String) {
        let files = FileManager.default
        if (try? files.removeItem(atPath: path)) != nil || fileID(of: path) == nil { return }
        unlock(path)
        try? files.removeItem(atPath: path)
    }

    private nonisolated func unlock(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        if info.st_flags != 0 { lchflags(path, 0) }
        guard info.st_mode & S_IFMT == S_IFDIR else { return }
        chmod(path, info.st_mode | S_IRWXU)
        for name in FileManager.default.names(in: path) { unlock(path + "/" + name) }
    }

    /// The cleanup's folder in the Trash, if it's still the same one.
    private func folder(of record: CleanupRecord) -> String? {
        record.folder.flatMap { fileID(of: $0) == record.folderID ? $0 : nil }
    }

    /// Clears up the folder of a finished cleanup. Anything else in it stays, such as newer versions that an app made since.
    private nonisolated func clearUp(_ folder: String) {
        for name in [Self.note, Self.list] { try? FileManager.default.removeItem(atPath: folder + "/" + name) }
        let hasFiles = FileManager.default.names(below: folder).contains { name in
            var info = stat()
            // Finder adds its own small file when someone looks inside.
            return name.lastPathName != ".DS_Store" && lstat(folder + "/" + name, &info) == 0 && info.st_mode & S_IFMT != S_IFDIR
        }
        if !hasFiles { try? FileManager.default.removeItem(atPath: folder) }
    }

    private nonisolated func write(_ record: CleanupRecord, in folder: URL) throws {
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent(Self.list))
    }

    private nonisolated func read(from folder: URL) -> CleanupRecord? {
        (try? Data(contentsOf: folder.appendingPathComponent(Self.list))).flatMap { try? JSONDecoder().decode(CleanupRecord.self, from: $0) }
    }

    private nonisolated func writeNote(in folder: URL, date: Date) throws {
        let text = """
        LowTide moved these files here on \(date.formatted(date: .long, time: .shortened)).

        To put them back, open LowTide and choose History.
        LowTide frees the space by itself after 7 days. To free it now, delete this folder.
        """
        try Data(text.utf8).write(to: folder.appendingPathComponent(Self.note))
    }
}
