import Foundation

/// What's ticked on the review sheet.
nonisolated struct CleanupPlan: Sendable {
    /// The groups with only their ticked items.
    let groups: [JunkGroup]

    init(_ groups: [JunkGroup], includeGoneForGood: Bool = true) {
        self.groups = Self.only(groups) { $0.isOn && !$0.isLocked }.filter { includeGoneForGood || $0.safety != .goneForGood }
    }

    var bytes: Int64 { groups.reduce(0) { $0 + $1.bytes } }

    fileprivate static func only(_ groups: [JunkGroup], _ isIncluded: (JunkItem) -> Bool) -> [JunkGroup] {
        groups.compactMap { group in
            var group = group
            group.items = group.items.filter(isIncluded)
            return group.items.isEmpty ? nil : group
        }
    }

    /// "App caches, old installers and 3 more"
    static func title(_ groups: [JunkGroup]) -> String {
        let names = groups.enumerated().map { $0 == 0 ? $1.name : inSentence($1.name) }
        return names.count > 2 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : names.joined(separator: " and ")
    }

    private static func inSentence(_ name: String) -> String {
        let names = ["Xcode", "Android", "AI", "Docker", "Mail", "Trash"]
        return names.contains { name.hasPrefix($0) } ? name : name.prefix(1).lowercased() + name.dropFirst()
    }
}

/// What a cleanup needs besides moving files. Tests replace these with pretend ones.
nonisolated struct CleanupHelpers: Sendable {
    var tools = Tools()
    /// True when iCloud has the whole file.
    var isInCloud: @Sendable (URL) -> Bool = Everyday.isSafelyInCloud
    /// Removes the copy on this Mac. The file stays in iCloud.
    var evict: @Sendable (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) }
    var removePhotos: @Sendable ([String]) async throws -> Void = PhotosApp.remove
}

extension Cleaner {
    /// Carries out a review sheet, each item the way it has to go. Makes one record for every way.
    func run(_ plan: CleanupPlan, keep: Bool, protected: [String], helpers: CleanupHelpers = CleanupHelpers(), now: Date = .now, progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> [CleanupRecord] {
        let total = Double(max(1, plan.bytes))
        var done = 0.0, made: [CleanupRecord] = []
        func part(_ isIncluded: (Removal) -> Bool) -> (groups: [JunkGroup], report: @Sendable (Double) -> Void)? {
            let groups = CleanupPlan.only(plan.groups) { isIncluded($0.removal) }
            guard !groups.isEmpty else { return nil }
            let start = done / total, share = Double(groups.reduce(0) { $0 + $1.bytes }) / total
            done += share * total
            return (groups, { progress(start + $0 * share) })
        }
        func parts(_ groups: [JunkGroup]) -> [String] { groups.map { "\($0.name) \($0.bytes.sizeText)" } }
        func batches(_ groups: [JunkGroup]) -> [Batch] { groups.map { Batch(targets: $0.items.flatMap(\.removal.targets), approved: $0.places) } }

        if let (groups, report) = part({ if case .trash = $0 { true } else { false } }) {
            let record = clean(title: CleanupPlan.title(groups), parts: parts(groups), batches: batches(groups), protected: protected, keep: keep, now: now, progress: report)
            if let record { made.append(record) }
        }
        if let (groups, report) = part({ if case .evict = $0 { true } else { false } }) {
            made.append(evict(title: CleanupPlan.title(groups), parts: parts(groups), batches: batches(groups), protected: protected, helpers, now: now, progress: report))
        }
        if let (groups, report) = part({ if case .photos = $0 { true } else { false } }) {
            made.append(await removePhotos(groups, helpers, now: now))
            report(1)
        }
        if let (groups, report) = part({ if case .forGood = $0 { true } else { false } }) {
            let record = clean(title: CleanupPlan.title(groups), parts: parts(groups), batches: batches(groups), protected: protected, keep: false, now: now, progress: report)
            if let record { made.append(record) }
        }
        if let (groups, report) = part({ if case .command = $0 { true } else { false } }) {
            made.append(runTools(groups, parts: parts(groups), helpers.tools, now: now, progress: report))
        }
        progress(1)
        return made
    }

    /// Removes this Mac's copy of files that are safely in iCloud.
    private func evict(title: String, parts: [String], batches: [Batch], protected: [String], _ helpers: CleanupHelpers, now: Date, progress: (Double) -> Void) -> CleanupRecord {
        let guardian = SafetyGuard(places: places, protected: protected), all = batches.flatMap { batch in batch.targets.map { ($0, batch.approved) } }
        var record = CleanupRecord(date: now, title: title, estimated: all.reduce(0) { $0 + $1.0.bytes }, bytes: 0, itemCount: 0, parts: parts + ["still in iCloud"], state: .freed)
        for (index, (target, approved)) in all.enumerated() {
            do throws(Refusal) {
                try guardian.check(target, approved: approved, staysInCloud: true)
                // Asked again right before, because the file may have changed since the scan.
                guard helpers.isInCloud(places.url(target.path)) else { throw .notInCloud }
                do { try helpers.evict(places.url(target.path)) } catch { throw .failed(error.localizedDescription) }
                record.bytes += target.bytes
                record.itemCount += 1
            } catch {
                record.skipped.append(.init(path: target.path, why: error))
            }
            progress(Double(index + 1) / Double(all.count))
        }
        record.freed = now
        if record.itemCount > 0 { note(record) }
        return record
    }

    private func removePhotos(_ groups: [JunkGroup], _ helpers: CleanupHelpers, now: Date) async -> CleanupRecord {
        let items = groups.flatMap(\.items), bytes = items.reduce(0) { $0 + $1.bytes }
        let ids = items.flatMap { item in if case .photos(let ids) = item.removal { ids } else { [String]() } }
        var record = CleanupRecord(date: now, title: "Similar photos", estimated: bytes, bytes: 0, itemCount: 0, parts: [count(ids.count, "photo")], state: .inPhotos(until: now.addingTimeInterval(30 * 86_400)))
        do {
            try await helpers.removePhotos(ids)
            record.bytes = bytes
            record.itemCount = ids.count
            note(record)
        } catch {
            record.state = .freed
            record.skipped = ids.map { .init(path: $0, why: .failed("Photos didn't remove it. \(error.localizedDescription)")) }
        }
        return record
    }

    /// Lets Docker or Xcode remove its own files.
    private func runTools(_ groups: [JunkGroup], parts: [String], _ tools: Tools, now: Date, progress: (Double) -> Void) -> CleanupRecord {
        let items = groups.flatMap(\.items)
        var record = CleanupRecord(date: now, title: CleanupPlan.title(groups), estimated: items.reduce(0) { $0 + $1.bytes }, bytes: 0, itemCount: 0, parts: parts, state: .freed)
        for (index, item) in items.enumerated() {
            guard case .command(let command) = item.removal else { continue }
            let answer = tools.run(command, 900)
            if let answer, answer.isFine {
                record.bytes += DeveloperTools.reclaimed(answer.output) ?? item.bytes
                record.itemCount += 1
            } else {
                let why = answer?.output.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init)
                record.skipped.append(.init(path: item.name, why: .failed(why ?? "\(command.tool.lastPathName) didn't answer.")))
            }
            progress(Double(index + 1) / Double(items.count))
        }
        record.freed = now
        if record.itemCount > 0 { note(record) }
        return record
    }
}
