import Foundation
import os

/// Everything one look at the Mac turned up, ready for the screens.
nonisolated struct Findings: Sendable {
    var scanned: Date
    var space: DiskSpace
    var hasFullAccess: Bool
    var everyday: [JunkGroup] = []
    var developer: [JunkGroup] = []
    var files: [BigFile] = []
    var apps: [InstalledApp] = []
    /// The size of every area, for the daily record behind "What grew".
    var areas: [String: Totals] = [:]
    var disk: StorageNode
    /// Loads what's inside a piece of the map.
    var open: @Sendable (StorageNode) -> StorageNode = { $0 }
    /// The size of the folders the person protects.
    var protected: [String: Int64] = [:]
}

/// Does the work behind the screens, away from the main thread.
///
/// It only reads the disk. Everything that moves or removes something goes through `Cleaner`.
nonisolated final class Caretaker: Sendable {
    /// What the app knows about the Mac it runs on. Tests use a pretend Mac.
    struct Surroundings: Sendable {
        var places = Places.thisMac
        /// The real folder that stands for "/".
        var root = "/System/Volumes/Data"
        var tools = Tools()
        var trashCan: any TrashCan = SystemTrash()
        var helpers = CleanupHelpers()
        /// Says whether the app with this bundle ID is running.
        var isOpen: @Sendable (String) -> Bool = { _ in false }
        /// Says whether macOS knows an app with this ID anywhere on the disk.
        var isRegistered: @Sendable (String) -> Bool = { _ in false }
        var lastOpened: @Sendable (String) -> Date? = AppCatalog.spotlightDate
        var shownName: @Sendable (String) -> String = AppCatalog.finderName
        var readSpace: @Sendable () -> DiskSpace? = { DiskSpace.read() }
        var hasFullAccess: @Sendable () -> Bool = { Access.isFull(.thisMac) }
        /// LowTide's own ID. It can't uninstall itself while it's running.
        var ownID = Bundle.main.bundleIdentifier

        func readApps() -> AppCatalog { AppCatalog.read(places, lastOpened: lastOpened, shownName: shownName) }
    }

    let around: Surroundings
    let cleaner: Cleaner
    let journal: Journal
    let system = SystemMonitor()
    let processes = ProcessMonitor()
    /// True when the list of protected folders couldn't be read, so the person has to be told.
    let lostProtected: Bool

    private struct State: Sendable {
        var mac: Mac?
        var scanner: DiskScanner?
        var protected: [String] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The screens that need more time than the scan itself. They fill in by themselves a little later.
    static let slowGroups = ["duplicates", "photos", "docker", "simulators"]

    init(_ around: Surroundings = Surroundings()) {
        self.around = around
        cleaner = Cleaner(places: around.places, trashCan: around.trashCan, isOpen: around.isOpen)
        journal = Journal(places: around.places)
        let protected = ProtectedFolders(places: around.places).load()
        lostProtected = protected == nil
        state.withLock { $0.protected = protected ?? [] }
    }

    var protected: [String] { state.withLock { $0.protected } }

    /// Saves the folders LowTide must never touch. Returns false when they couldn't be saved.
    func protect(_ folders: [String]) -> Bool {
        state.withLock { $0.protected = folders }
        return ProtectedFolders(places: around.places).save(folders)
    }

    // MARK: Starting up

    /// Finishes cleanups that were cut off, and frees the ones whose 7 days are over.
    @concurrent func begin() async -> [CleanupRecord] {
        await cleaner.recover()
        return await cleaner.tidy()
    }

    private var savedScan: URL { around.places.support.appendingPathComponent("last.scan") }

    /// What the last scan found, so there's something to show right after opening LowTide.
    @concurrent func savedFindings() async -> Findings? {
        guard let data = try? Data(contentsOf: savedScan), let tree = DiskTree(packed: data), let space = around.readSpace() else { return nil }
        return await look(at: tree, space)
    }

    // MARK: Scanning

    /// Measures the whole disk. Returns nil when it was stopped.
    /// - Parameter quietly: uses fewer threads and gives way to everything else.
    @concurrent func scan(quietly: Bool = false, progress: @escaping @Sendable (Double, DiskScanner.Progress) -> Void = { _, _ in }) async -> Findings? {
        let isFull = around.hasFullAccess()
        // Without full access, these folders would make macOS ask a question for each of them.
        let scanner = DiskScanner(start: around.root, skip: isFull ? [] : Access.skipped.map(around.places.expand), threads: quietly ? 2 : DiskScanner.usualThreads)
        let expected = state.withLock { state -> Int64 in
            state.scanner?.cancel()
            state.scanner = scanner
            return state.mac?.tree.totals[0].bytes ?? 0
        }
        let space = around.readSpace(), whole = Double(max(1, expected > 0 ? expected : (space?.dataUsed ?? 0) * 9 / 10))
        let watcher = Task {
            while !Task.isCancelled {
                let now = scanner.progress
                progress(min(0.97, Double(now.bytes) / whole), now)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        let tree = await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                DispatchQueue.global(qos: quietly ? .utility : .userInitiated).async { done.resume(returning: scanner.run()) }
            }
        } onCancel: {
            scanner.cancel()
        }
        watcher.cancel()
        guard let tree, let space = around.readSpace() else { return nil }

        let findings = await look(at: tree, space, isFull)
        journal.note(used: space.used)
        journal.note(areas: findings.areas.mapValues(\.bytes))
        if let data = tree.packed() {
            try? FileManager.default.createDirectory(at: around.places.support, withIntermediateDirectories: true)
            try? data.write(to: savedScan, options: .atomic)
        }
        return findings
    }

    /// Makes the lists again from the last scan, for example after an app was opened or closed.
    @concurrent func lookAgain() async -> Findings? {
        guard let tree = state.withLock({ $0.mac?.tree }), let space = around.readSpace() else { return nil }
        return await look(at: tree, space)
    }

    private func look(at tree: DiskTree, _ space: DiskSpace, _ isFull: Bool? = nil) async -> Findings {
        // The same scan again, so what was measured closely before still holds.
        let freed = state.withLock { state in state.mac.flatMap { $0.tree.scanned == tree.scanned ? $0.freed : nil } } ?? FreedSpaces()
        let mac = Mac(places: around.places, tree: tree, apps: around.readApps(), hasFullAccess: isFull ?? around.hasFullAccess(), isOpen: around.isOpen, isRegistered: around.isRegistered, tools: around.tools, freed: freed)
        let protected = state.withLock { state -> [String] in
            state.mac = mac
            return state.protected
        }
        let records = await cleaner.records, guardian = SafetyGuard(places: around.places, protected: protected)

        async let everyday = Self.all([
            { Everyday.caches(mac) }, { Everyday.installers(mac) }, { Everyday.leftovers(mac) }, { Everyday.logs(mac) }, { Everyday.iCloud(mac) },
            { Duplicates.group(places: mac.places) }, { SimilarPhotos.group(places: mac.places) },
            { Everyday.mail(mac) }, { Everyday.browsers(mac) }, { Everyday.trash(mac, except: records) },
        ], guardian)
        async let developer = Self.all([
            { DeveloperTools.xcode(mac) }, { DeveloperTools.android(mac) }, { DeveloperTools.packages(mac) }, { DeveloperTools.models(mac) },
            { DeveloperTools.dockerGroup }, { DeveloperTools.simulatorGroup }, { DeveloperTools.projects(mac) }, { DeveloperTools.agents(mac) },
        ], guardian)
        async let files = Self.away { BigFiles.find(mac, protected: protected) }
        async let apps = Self.away { [own = around.ownID] in AppFiles.all(mac).filter { $0.id != own } }

        let lists = await (everyday: everyday, developer: developer)
        let returning = (lists.everyday + lists.developer).filter { $0.safety == .comesBack }.flatMap { $0.items.flatMap(\.removal.targets) }
        let map = MapBuilder(mac, space: space, returning: returning)
        return await Findings(
            scanned: tree.scanned, space: space, hasFullAccess: mac.hasFullAccess, everyday: lists.everyday, developer: lists.developer, files: files, apps: apps,
            areas: map.areaTotals(), disk: map.root(), open: { map.opened($0) },
            protected: Dictionary(protected.map { ($0, mac.totals($0)?.bytes ?? 0) }) { $1 }
        )
    }

    /// Runs the finders at the same time, and drops anything the safety rules wouldn't let go anyway.
    private static func all(_ finders: [@Sendable () -> JunkGroup], _ guardian: SafetyGuard) async -> [JunkGroup] {
        await withTaskGroup(of: (Int, JunkGroup).self) { group in
            for (index, find) in finders.enumerated() { group.addTask { (index, find().allowed(by: guardian).withoutCrumbs) } }
            var found: [(Int, JunkGroup)] = []
            for await one in group { found.append(one) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    @concurrent private static func away<T: Sendable>(_ work: @Sendable () -> T) async -> T { work() }

    // MARK: Slower searches

    /// Looks for duplicates and similar photos, and asks Docker and Xcode. Reports every list as soon as it's ready.
    @concurrent func lookCloser(photosApp: Bool = false, _ found: @escaping @Sendable (JunkGroup) async -> Void) async {
        guard let mac = state.withLock({ $0.mac }) else { return }
        let protected = protected, guardian = SafetyGuard(places: around.places, protected: protected)
        let flag = OSAllocatedUnfairLock(initialState: false), isCancelled: @Sendable () -> Bool = { flag.withLock { $0 } }
        let searches: [@Sendable () -> JunkGroup?] = [
            { Duplicates.find(mac, protected: protected, isCancelled: isCancelled) }, { SimilarPhotos.find(mac, protected: protected, photosApp: photosApp ? PhotosApp() : nil, isCancelled: isCancelled) },
            { DeveloperTools.docker(mac) }, { DeveloperTools.simulators(mac) },
        ]
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for search in searches {
                    group.addTask {
                        // These wait for other programs or read whole files, so they get threads of their own.
                        let result = await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: search()) } }
                        if let result, !isCancelled() { await found(result.allowed(by: guardian).withoutCrumbs) }
                    }
                }
            }
        } onCancel: {
            flag.withLock { $0 = true }
        }
    }

    // MARK: Cleaning

    @concurrent func clean(_ plan: CleanupPlan, keep: Bool, progress: @escaping @Sendable (Double) -> Void) async -> [CleanupRecord] {
        await cleaner.run(plan, keep: keep, protected: protected, helpers: around.helpers, progress: progress)
    }

    /// Moves files someone picked from a list or the map to the Trash.
    @concurrent func trash(_ files: [(path: String, bytes: Int64)], title: String, parts: [String]) async -> CleanupRecord? {
        let targets = files.compactMap { Target($0.path, bytes: $0.bytes, in: around.places) }
        return await cleaner.trash(title: title, parts: parts, batch: Batch(targets: targets, approved: MapBuilder.personalPlaces(around.places)), protected: protected)
    }

    @concurrent func uninstall(_ app: InstalledApp, keepsData: Bool = false) async -> CleanupRecord? { await cleaner.uninstall(app, keepsData: keepsData, protected: protected) }

    /// Clears an app's caches, and its settings and data too when `everything` is true. The app itself stays.
    @concurrent func clear(_ app: InstalledApp, everything: Bool) async -> CleanupRecord? {
        let caches = Batch(targets: everything ? app.caches : app.caches + app.innerCaches, approved: Everyday.cachePlaces)
        let batches = everything ? [Batch(targets: app.data, approved: AppFiles.approvedData), caches] : [caches]
        return await cleaner.clean(title: everything ? "\(app.name) settings and data" : "\(app.name) caches", parts: ["the app itself stays"], batches: batches, protected: protected, keep: true)
    }

    // MARK: Records

    /// Notes how full the disk is. Called about once an hour.
    func noteSpace() {
        if let space = around.readSpace() { journal.note(used: space.used) }
        journal.tidy()
    }

    /// Notes the memory of every larger app. Called once a minute.
    func note(_ running: [RunningApp]) {
        journal.note(memory: running.filter { $0.memory >= 50_000_000 }.map { ($0.id, $0.name, $0.memory) })
    }

    /// Looks for apps that keep using more memory. `opened` says when an app was started.
    func climbs(_ running: [RunningApp], opened: [String: Date], now: Date = .now) -> [String: Climb] {
        let large = running.filter { $0.memory >= 700_000_000 }.map(\.id)
        guard !large.isEmpty else { return [:] }
        let points = journal.memory(since: now.addingTimeInterval(-7 * 86_400), step: 600, only: large)
        return points.reduce(into: [:]) { result, one in result[one.key] = Climb.find(one.value, opened: opened[one.key]) }
    }
}

nonisolated extension JunkGroup {
    /// The same group, or an empty one when there's too little in it to be worth a look.
    var withoutCrumbs: JunkGroup {
        guard bytes < 100_000 else { return self }
        var group = self
        group.items = items.filter(\.isLocked)
        return group
    }

    /// The same group without anything the safety rules would refuse, such as things in a protected folder.
    func allowed(by guardian: SafetyGuard) -> JunkGroup {
        var group = self
        group.items = items.compactMap { item in
            func isAllowed(_ target: Target, staysInCloud: Bool = false) -> Bool { (try? guardian.checkPlace(target.path, approved: places, staysInCloud: staysInCloud)) != nil }
            var item = item
            if !item.shots.isEmpty { return item.shots.allSatisfy { $0.target.map { isAllowed($0) } ?? true } ? item : nil }
            switch item.removal {
            case .trash(let targets): item.removal = .trash(targets.filter { isAllowed($0) })
            case .forGood(let targets): item.removal = .forGood(targets.filter { isAllowed($0) })
            case .evict(let targets): item.removal = .evict(targets.filter { isAllowed($0, staysInCloud: true) })
            case .command, .photos: return item
            }
            let targets = item.removal.targets
            // Locked lines without targets only inform, such as Docker's volumes.
            if targets.isEmpty { return item.isLocked ? item : nil }
            item.bytes = targets.reduce(0) { $0 + $1.bytes }
            return item
        }
        return group
    }
}

/// The folders under "Never touch", saved in LowTide's own folder.
nonisolated struct ProtectedFolders: Sendable {
    private let file: URL

    init(places: Places) { file = places.support.appendingPathComponent("never-touch.json") }

    /// Returns nil when there is a list, but it can't be read.
    func load() -> [String]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
    }

    func save(_ folders: [String]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(folders).write(to: file, options: .atomic)
            return true
        } catch { return false }
    }
}
