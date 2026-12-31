import Foundation
import SQLite3

/// LowTide's diary: how full the disk was, how big each area was, and how much memory each app used.
/// It stays on this Mac, in LowTide's own folder.
nonisolated final class Journal: @unchecked Sendable {
    private let file: URL
    private var database: OpaquePointer?
    private let lock = NSLock()

    init(file: URL) {
        self.file = file
        lock.withLock { _ = isOpen() }
    }

    convenience init(places: Places) { self.init(file: places.support.appendingPathComponent("journal.sqlite")) }

    deinit { sqlite3_close(database) }

    /// Opens the diary when that's still needed. If the disk is too full for it now, the next call tries again.
    private func isOpen() -> Bool {
        if database != nil { return true }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var problem = open()
        if [SQLITE_CORRUPT, SQLITE_NOTADB].contains(problem) {
            // A damaged diary is kept next to a new one.
            for ending in ["", "-wal", "-shm"] {
                try? FileManager.default.moveItem(atPath: file.path + ending, toPath: file.path + ".damaged" + ending)
            }
            problem = open()
        }
        return problem == nil
    }

    /// Returns what went wrong, if anything did.
    private func open() -> Int32? {
        let steps = [
            "PRAGMA journal_mode = WAL", "PRAGMA synchronous = NORMAL",
            "CREATE TABLE IF NOT EXISTS space(time INTEGER PRIMARY KEY, used INTEGER NOT NULL)",
            "CREATE TABLE IF NOT EXISTS area(day INTEGER, name TEXT, bytes INTEGER NOT NULL, PRIMARY KEY(day, name)) WITHOUT ROWID",
            "CREATE TABLE IF NOT EXISTS app(id INTEGER PRIMARY KEY, bundle TEXT UNIQUE NOT NULL, name TEXT NOT NULL)",
            "CREATE TABLE IF NOT EXISTS memory(time INTEGER, app INTEGER, bytes INTEGER NOT NULL, PRIMARY KEY(time, app)) WITHOUT ROWID",
        ]
        if sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK {
            sqlite3_busy_timeout(database, 2000)
            if steps.allSatisfy({ run($0) }) { return nil }
        }
        let problem = sqlite3_errcode(database)
        sqlite3_close(database)
        database = nil
        return problem
    }

    // MARK: Disk space

    /// Remembers one reading an hour.
    func note(used: Int64, at date: Date = .now) {
        change { run("INSERT OR REPLACE INTO space VALUES(?, ?)", [.int(date.hour), .int(used)]) }
    }

    /// The last reading of each day, oldest first.
    func used(since: Date) -> [UsedPoint] {
        rows("SELECT max(time), used FROM space WHERE time >= ? GROUP BY time / 86400 ORDER BY 1", [.int(since.seconds)]) { row in
            UsedPoint(date: Date(timeIntervalSince1970: Double(row.int(0))), bytes: row.int(1))
        }
    }

    // MARK: Areas

    /// Remembers the size of every area once a day.
    func note(areas: [String: Int64], at date: Date = .now) {
        let day = date.seconds / 86_400
        change {
            run("DELETE FROM area WHERE day = ?", [.int(day)])
                && areas.allSatisfy { run("INSERT INTO area VALUES(?, ?, ?)", [.int(day), .text($0.key), .int($0.value)]) }
        }
    }

    /// The sizes on the last day that's at least `days` ago, and how long ago that was.
    /// Returns nil until the diary goes back that far. A diary that's a little short still counts.
    func areas(daysAgo days: Int, now: Date = .now) -> (days: Int, sizes: [String: Int64])? {
        let today = now.seconds / 86_400
        let wanted = rows("SELECT max(day) FROM area WHERE day <= ?", [.int(today - Int64(days))]) { $0.isNull(0) ? nil : $0.int(0) }.first ?? nil
        let oldest = rows("SELECT min(day) FROM area", []) { $0.isNull(0) ? nil : $0.int(0) }.first ?? nil
        guard let day = wanted ?? oldest.flatMap({ Double(today - $0) >= Double(days) * 0.9 ? $0 : nil }) else { return nil }
        let sizes = rows("SELECT name, bytes FROM area WHERE day = ?", [.int(day)]) { ($0.text(0), $0.int(1)) }
        return (Int(today - day), Dictionary(sizes) { $1 })
    }

    // MARK: Memory

    /// Remembers how much memory each app uses. Called about once a minute.
    func note(memory: [(bundle: String, name: String, bytes: Int64)], at date: Date = .now) {
        let minute = date.seconds / 60 * 60
        change {
            memory.allSatisfy { app in
                run("INSERT INTO app(bundle, name) VALUES(?, ?) ON CONFLICT(bundle) DO UPDATE SET name = excluded.name", [.text(app.bundle), .text(app.name)])
                    && run("INSERT OR REPLACE INTO memory SELECT ?, id, ? FROM app WHERE bundle = ?", [.int(minute), .int(app.bytes), .text(app.bundle)])
            }
        }
    }

    /// Memory of each app since a date, averaged over `step` seconds.
    func memory(since: Date, step: Int, only bundles: [String]? = nil) -> [String: [MemoryPoint]] {
        var values: [Value] = [.int(since.seconds)]
        var filter = ""
        if let bundles {
            filter = " AND app.bundle IN (\(bundles.map { _ in "?" }.joined(separator: ",")))"
            values += bundles.map { .text($0) }
        }
        let points = rows("SELECT app.bundle, time / \(step) * \(step), avg(bytes) FROM memory JOIN app ON app.id = memory.app WHERE time >= ?\(filter) GROUP BY 1, 2 ORDER BY 2", values) { row in
            MemoryPoint(app: row.text(0), date: Date(timeIntervalSince1970: Double(row.int(1))), bytes: row.int(2))
        }
        return Dictionary(grouping: points, by: \.app)
    }

    // MARK: Keeping it small

    /// Keeps every minute for a day, every 10 minutes for a week, and every hour for a month.
    func tidy(now: Date = .now) {
        func ago(_ days: Double) -> Int64 { now.addingTimeInterval(-days * 86_400).seconds }
        change {
            [(1.0, 600), (7.0, 3600)].allSatisfy { older, step in
                let limit = Value.int(ago(older) / Int64(step) * Int64(step))
                return run("CREATE TEMP TABLE IF NOT EXISTS packed(time INTEGER, app INTEGER, bytes INTEGER)")
                    && run("DELETE FROM packed")
                    && run("INSERT INTO packed SELECT time / \(step) * \(step), app, avg(bytes) FROM memory WHERE time < ? GROUP BY 1, 2", [limit])
                    && run("DELETE FROM memory WHERE time < ?", [limit])
                    && run("INSERT INTO memory SELECT * FROM packed")
            }
                && run("DELETE FROM memory WHERE time < ?", [.int(ago(31))])
                && run("DELETE FROM app WHERE id NOT IN (SELECT DISTINCT app FROM memory)")
                // One reading a day is enough after a week.
                && run("DELETE FROM space WHERE time < ? AND time NOT IN (SELECT max(time) FROM space GROUP BY time / 86400)", [.int(ago(7))])
                && run("DELETE FROM space WHERE time < ?", [.int(ago(800))])
                && run("DELETE FROM area WHERE day < ?", [.int(ago(800) / 86_400)])
        }
    }

    func count(_ table: String) -> Int { rows("SELECT count(*) FROM \(table)", []) { Int($0.int(0)) }.first ?? 0 }

    // MARK: SQLite

    private enum Value { case int(Int64), text(String) }

    private struct Row {
        let statement: OpaquePointer?
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        func isNull(_ column: Int32) -> Bool { sqlite3_column_type(statement, column) == SQLITE_NULL }
    }

    /// Makes a change completely, or not at all when a step fails, for example because the disk is full.
    private func change(_ steps: () -> Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard isOpen(), run("BEGIN") else { return }
        if !(steps() && run("COMMIT")) { _ = run("ROLLBACK") }
    }

    /// Only for use while the lock is held.
    private func run(_ text: String, _ values: [Value] = []) -> Bool {
        guard let statement = prepare(text, values) else { return false }
        defer { sqlite3_finalize(statement) }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW { step = sqlite3_step(statement) }
        return step == SQLITE_DONE
    }

    private func rows<T>(_ text: String, _ values: [Value], _ read: (Row) -> T) -> [T] {
        lock.lock()
        defer { lock.unlock() }
        guard isOpen(), let statement = prepare(text, values) else { return [] }
        defer { sqlite3_finalize(statement) }
        var found: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW { found.append(read(Row(statement: statement))) }
        return found
    }

    private func prepare(_ text: String, _ values: [Value]) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, text, -1, &statement, nil) == SQLITE_OK else { return nil }
        for (index, value) in values.enumerated() {
            switch value {
            case .int(let number): sqlite3_bind_int64(statement, Int32(index + 1), number)
            // The last argument asks SQLite to copy the text.
            case .text(let text): sqlite3_bind_text(statement, Int32(index + 1), text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
        }
        return statement
    }
}

nonisolated struct UsedPoint: Identifiable, Sendable, Equatable {
    let date: Date
    let bytes: Int64
    var id: Date { date }
    var gb: Double { Double(bytes) / 1e9 }
}

nonisolated struct MemoryPoint: Identifiable, Sendable, Equatable {
    /// The app's bundle ID.
    let app: String
    let date: Date
    let bytes: Int64
    var id: String { app + String(date.timeIntervalSinceReferenceDate) }
    var gb: Double { Double(bytes) / 1e9 }
}

nonisolated private extension Date {
    var seconds: Int64 { Int64(timeIntervalSince1970) }
    var hour: Int64 { seconds / 3600 * 3600 }
}
