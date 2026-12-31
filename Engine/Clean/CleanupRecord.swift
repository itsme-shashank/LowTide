import Foundation

/// One cleanup, kept so it can be undone and looked up later.
nonisolated struct CleanupRecord: Identifiable, Sendable, Codable, Equatable {
    enum State: Equatable, Sendable, Codable {
        /// In the Trash, and can still be put back until this date.
        case waiting(until: Date)
        /// In Recently Deleted in the Photos app, which removes them on this date.
        case inPhotos(until: Date)
        case freed
        case putBack
    }

    /// One thing that moved, and where it is now.
    struct Item: Sendable, Codable, Equatable {
        var from: String
        /// Its real location in the Trash. Nil once it's gone or was never in the Trash.
        var now: String?
        var bytes: Int64
        var fileID: UInt64
        var app: String?
    }

    var id = UUID()
    var date = Date.now
    /// When the space really came back.
    var freed: Date?
    var title: String
    /// What the scan promised.
    var estimated: Int64
    /// What was really moved or removed.
    var bytes: Int64
    var itemCount: Int
    /// What it was made of, such as "App caches 3.4 GB".
    var parts: [String]
    var state: State
    var items: [Item] = []
    /// The folder in the Trash that holds the whole cleanup, if there is one.
    var folder: String?
    var folderID: UInt64?
    var skipped: [Skipped] = []
    /// What had a newer version when it was put back. The newer one is in the Trash now.
    var replaced: [String] = []

    struct Skipped: Sendable, Codable, Equatable {
        var path: String
        var why: Refusal
    }

    var gb: Double { Double(bytes) / 1e9 }
    var isWaiting: Bool { if case .waiting = state { true } else { false } }
}

/// The list of cleanups, saved in LowTide's own folder.
nonisolated struct Ledger: Sendable {
    let file: URL

    init(places: Places) { file = places.support.appendingPathComponent("cleanups.json") }

    func load() -> [CleanupRecord] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let data = try? Data(contentsOf: file), let records = try? decoder.decode([CleanupRecord].self, from: data) { return records }
        // Keep a list that can't be read, so nothing in it is lost, and start a new one.
        try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date.now.timeIntervalSince1970)).json"))
        return []
    }

    func save(_ records: [CleanupRecord]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(records).write(to: file, options: .atomic)
    }
}
