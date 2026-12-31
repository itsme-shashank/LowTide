import Foundation

/// What was added up for a folder, including everything below it.
nonisolated struct Totals: Equatable, Sendable {
    /// Space on disk. Files that share space with a copy are counted once.
    var bytes: Int64 = 0
    /// The part that is shared with a copy or a link, wherever that is. It only comes back when the last one goes.
    var shared: Int64 = 0
    /// The part nobody has opened or changed for a year.
    var forgotten: Int64 = 0
    /// The parts that arrived in the last 30, 90 and 365 days.
    var month: Int64 = 0
    var quarter: Int64 = 0
    var year: Int64 = 0
    var files: Int64 = 0
    /// When something in here was last opened, changed or added. Seconds since 1970.
    var newest: UInt32 = 0

    static func + (a: Totals, b: Totals) -> Totals {
        Totals(
            bytes: a.bytes + b.bytes, shared: a.shared + b.shared, forgotten: a.forgotten + b.forgotten,
            month: a.month + b.month, quarter: a.quarter + b.quarter, year: a.year + b.year,
            files: a.files + b.files, newest: max(a.newest, b.newest)
        )
    }
    static func += (a: inout Totals, b: Totals) { a = a + b }

    /// Takes away a part that is shown somewhere else.
    func without(_ part: Totals) -> Totals {
        Totals(
            bytes: max(0, bytes - part.bytes), shared: max(0, shared - part.shared), forgotten: max(0, forgotten - part.forgotten),
            month: max(0, month - part.month), quarter: max(0, quarter - part.quarter), year: max(0, year - part.year),
            files: max(0, files - part.files), newest: newest
        )
    }
}

/// A file of 1 MB or more. Smaller files are only added up.
nonisolated struct FileEntry: Equatable, Sendable {
    var folder: Int
    var name: String
    var bytes: Int64
    /// Identifies the file even if it moves.
    var fileID: UInt64
    /// Seconds since 1970. `opened` is 0 when macOS has no record of it.
    var opened: UInt32
    var modified: UInt32
    var added: UInt32
    /// What it adds to its folder's total. Less than `bytes` when a copy or another link shares the space.
    var counted: Int64
    /// Nobody opened or changed it for a year.
    var isForgotten: Bool

    /// True if deleting it frees less than its size.
    var sharesSpace: Bool { counted < bytes }
    /// The last time anything happened to it that we know of.
    var touched: UInt32 { max(opened, modified) }
}

/// Everything a scan found: every folder with its totals, and every file of 1 MB or more.
///
/// Folder 0 is "/". A folder always comes after its parent.
nonisolated struct DiskTree: Sendable {
    struct Flags: OptionSet, Sendable {
        let rawValue: UInt8
        /// macOS didn't let us look inside.
        static let refused = Flags(rawValue: 1)
        /// We chose not to look inside, so macOS doesn't ask for permission.
        static let skipped = Flags(rawValue: 2)
        /// The contents are only in the cloud.
        static let inCloud = Flags(rawValue: 4)
    }

    let scanned: Date
    let seconds: Double
    private(set) var parents: [Int32]
    private(set) var flags: [UInt8]
    private(set) var totals: [Totals]
    let files: [FileEntry]
    private let nameBytes: [UInt8]
    private let nameStarts: [UInt32]
    /// The folders inside folder `i` are `childList[childStarts[i]..<childStarts[i + 1]]`.
    private let childStarts: [Int32]
    private let childList: [Int32]
    /// Files are sorted by folder, so the files in folder `i` sit together.
    private let fileStarts: [Int32]

    var count: Int { parents.count }
    /// Nothing scanned yet.
    static let empty = DiskTree(scanned: .distantPast, seconds: 0, parents: [0], flags: [0], own: [Totals()], nameBytes: [], nameStarts: [0, 0], files: [])

    /// `own` holds what sits directly in each folder. The totals of folders below are added here.
    init(scanned: Date, seconds: Double, parents: [Int32], flags: [UInt8], own: [Totals], nameBytes: [UInt8], nameStarts: [UInt32], files: [FileEntry]) {
        self.scanned = scanned
        self.seconds = seconds
        self.parents = parents
        self.flags = flags
        self.nameBytes = nameBytes
        self.nameStarts = nameStarts

        var totals = own
        for i in stride(from: totals.count - 1, to: 0, by: -1) { totals[Int(parents[i])] += totals[i] }
        self.totals = totals

        var starts = [Int32](repeating: 0, count: parents.count + 1)
        for i in parents.indices.dropFirst() { starts[Int(parents[i]) + 1] += 1 }
        for i in 1..<starts.count { starts[i] += starts[i - 1] }
        var next = starts, list = [Int32](repeating: 0, count: max(0, parents.count - 1))
        for i in parents.indices.dropFirst() {
            let parent = Int(parents[i])
            list[Int(next[parent])] = Int32(i)
            next[parent] += 1
        }
        childStarts = starts
        childList = list

        self.files = files.sorted { ($0.folder, $0.name) < ($1.folder, $1.name) }
        var fileStarts = [Int32](repeating: 0, count: parents.count + 1)
        for file in files { fileStarts[file.folder + 1] += 1 }
        for i in 1..<fileStarts.count { fileStarts[i] += fileStarts[i - 1] }
        self.fileStarts = fileStarts
    }

    // MARK: Looking around

    func name(_ folder: Int) -> String {
        folder == 0 ? "/" : String(decoding: nameBytes[Int(nameStarts[folder])..<Int(nameStarts[folder + 1])], as: UTF8.self)
    }

    func parent(_ folder: Int) -> Int { Int(parents[folder]) }

    func folders(in folder: Int) -> [Int] {
        childList[Int(childStarts[folder])..<Int(childStarts[folder + 1])].map(Int.init)
    }

    func files(in folder: Int) -> ArraySlice<FileEntry> {
        files[Int(fileStarts[folder])..<Int(fileStarts[folder + 1])]
    }

    func has(_ flag: Flags, _ folder: Int) -> Bool { flags[folder] & flag.rawValue != 0 }

    /// The full path of a folder: "/Users/you/Library".
    func path(_ folder: Int) -> String {
        var names: [String] = [], i = folder
        while i > 0 { names.append(name(i)); i = Int(parents[i]) }
        return "/" + names.reversed().joined(separator: "/")
    }

    func path(_ file: FileEntry) -> String { path(file.folder).adding(file.name) }

    /// Finds a file of 1 MB or more by its full path.
    func file(at path: String) -> FileEntry? {
        guard let folder = folder(at: path.parentPath) else { return nil }
        let name = path.lastPathName
        return files(in: folder).first { $0.name == name }
    }

    func child(_ wanted: String, of folder: Int) -> Int? {
        let bytes = Array(wanted.utf8)
        for index in childList[Int(childStarts[folder])..<Int(childStarts[folder + 1])] {
            let start = Int(nameStarts[Int(index)]), end = Int(nameStarts[Int(index) + 1])
            if end - start == bytes.count && nameBytes[start..<end].elementsEqual(bytes) { return Int(index) }
        }
        // macOS treats "Documents" and "documents" as the same folder.
        return folders(in: folder).first { name($0).compare(wanted, options: [.caseInsensitive]) == .orderedSame }
    }

    /// Finds a folder by its full path.
    func folder(at path: String) -> Int? {
        var folder = 0
        for part in path.split(separator: "/") {
            guard let next = child(String(part), of: folder) else { return nil }
            folder = next
        }
        return folder
    }

    func totals(at path: String) -> Totals? { folder(at: path).map { totals[$0] } }

    /// Every folder below `folder`, found depth first. Return false from `visit` to skip what's inside one.
    func walk(_ folder: Int, _ visit: (Int) -> Bool) {
        var stack = [folder]
        while let next = stack.popLast() {
            guard visit(next) else { continue }
            stack.append(contentsOf: folders(in: next))
        }
    }

    // MARK: Keeping the last scan

    private static let version: UInt32 = 3

    /// Packs the scan so LowTide can show it again after a restart.
    func packed() -> Data? {
        var out = Data()
        func put<T>(_ values: [T]) {
            withUnsafeBytes(of: UInt32(values.count).littleEndian) { out.append(contentsOf: $0) }
            values.withUnsafeBytes { out.append(contentsOf: $0) }
        }
        put([Self.version])
        put([scanned.timeIntervalSince1970, seconds])
        put(parents)
        put(flags)
        put(nameBytes)
        put(nameStarts)
        var sums: [Int64] = [], entries: [Int64] = [], names: [UInt8] = []
        for t in totals { sums += [t.bytes, t.shared, t.forgotten, t.month, t.quarter, t.year, t.files, Int64(t.newest)] }
        for f in files {
            entries += [Int64(f.folder), f.bytes, Int64(bitPattern: f.fileID), Int64(f.opened), Int64(f.modified), Int64(f.added), f.counted, f.isForgotten ? 1 : 0]
            names += f.name.utf8
            names.append(0)
        }
        put(sums)
        put(entries)
        put(names)
        return try? (out as NSData).compressed(using: .lz4) as Data
    }

    init?(packed: Data) {
        guard let data = try? (packed as NSData).decompressed(using: .lz4) as Data else { return nil }
        var at = 0, isBroken = false
        func take<T>(_: T.Type) -> [T] {
            guard !isBroken, at + 4 <= data.count else { isBroken = true; return [] }
            let count = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) })
            let size = count * MemoryLayout<T>.stride
            guard at + 4 + size <= data.count else { isBroken = true; return [] }
            defer { at += 4 + size }
            return [T](unsafeUninitializedCapacity: count) { buffer, filled in
                data.withUnsafeBytes { UnsafeMutableRawBufferPointer(buffer).copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[(at + 4)..<(at + 4 + size)])) }
                filled = count
            }
        }
        guard take(UInt32.self) == [Self.version] else { return nil }
        let times = take(Double.self)
        let parents = take(Int32.self), flags = take(UInt8.self), nameBytes = take(UInt8.self), nameStarts = take(UInt32.self)
        let sums = take(Int64.self), entries = take(Int64.self), names = take(UInt8.self)
        guard !isBroken, times.count == 2, parents.count > 0, flags.count == parents.count, nameStarts.count == parents.count + 1, sums.count == parents.count * 8, entries.count % 8 == 0 else { return nil }

        // Every name ends with a zero byte, which can't be part of a file name.
        let fileNames = names.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0, as: UTF8.self) }
        guard fileNames.count == entries.count / 8 else { return nil }
        let files = fileNames.enumerated().map { i, name in
            let e = entries[(i * 8)..<(i * 8 + 8)], s = e.startIndex
            return FileEntry(folder: Int(e[s]), name: name, bytes: e[s + 1], fileID: UInt64(bitPattern: e[s + 2]), opened: UInt32(e[s + 3]), modified: UInt32(e[s + 4]), added: UInt32(e[s + 5]), counted: e[s + 6], isForgotten: e[s + 7] == 1)
        }
        let totals = (0..<parents.count).map { i in
            let s = i * 8
            return Totals(bytes: sums[s], shared: sums[s + 1], forgotten: sums[s + 2], month: sums[s + 3], quarter: sums[s + 4], year: sums[s + 5], files: sums[s + 6], newest: UInt32(sums[s + 7]))
        }
        self.init(scanned: Date(timeIntervalSince1970: times[0]), seconds: times[1], parents: parents, flags: flags, own: parents.map { _ in Totals() }, nameBytes: nameBytes, nameStarts: nameStarts, files: files)
        self.totals = totals
    }
}

nonisolated extension Date {
    /// A time from the scan, or nil when macOS has no record.
    init?(stamp: UInt32) {
        if stamp == 0 { return nil }
        self.init(timeIntervalSince1970: Double(stamp))
    }
    var stamp: UInt32 { UInt32(clamping: Int64(timeIntervalSince1970)) }
}
