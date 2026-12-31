import SwiftUI

/// Holds everything the screens show, and passes on what people do to `Caretaker`.
@Observable
final class AppStore {
    enum Sheet: Identifiable {
        case clean(CleanArea)
        case access
        var id: String {
            switch self {
            case .clean(let area): "clean-\(area)"
            case .access: "access"
            }
        }
    }

    enum Scan: Equatable {
        /// LowTide hasn't looked at this Mac yet.
        case never
        /// How far it is, and what it's reading.
        case scanning(Double, String)
        case done
    }

    /// Something people should know, such as why a file stayed where it was.
    struct Notice {
        let title: String
        let detail: String
    }

    // Where the person is
    var screen = Screen.overview
    var storageTab = StorageTab.map
    var appsTab = AppsTab.installed
    var sheet: Sheet?
    var notice: Notice?

    // Storage
    var space = DiskSpace.read() ?? DiskSpace(capacity: 1, free: 1, available: 1, dataUsed: 0)
    var scan = Scan.never
    var lastChecked: Date?
    var hasFullAccess = true
    /// Duplicates, similar photos, Docker and simulators take longer, so they arrive a little after the rest.
    var isLookingCloser = false
    var everyday: [JunkGroup] = []
    var developer: [JunkGroup] = []
    var files: [BigFile] = []
    var disk: StorageNode?
    /// What was moved to the Trash since the last scan, and when.
    var trashed: [String: Date] = [:]
    var records: [CleanupRecord] = []
    var neverTouch: [ProtectedFolder] = []
    var isBusy = false

    // Over time
    var usedHistory: [UsedPoint] = []
    var growth: [GrowthRange: Growth.Changes] = [:]

    // Apps
    var apps: [InstalledApp] = []
    var startup: [StartupItem] = []
    var updates: [String: AppUpdate] = [:]
    var updateCheck = UpdateCheck.never
    /// The app that Homebrew is updating now.
    var updating: String?

    // Now
    var now = Readings()
    var processor: [Double] = []
    var graphics: [Double] = []
    var temperature: [Double] = []
    var download: [Double] = []
    var running: [RunningApp] = []
    /// Apps that can be quit, and when they were opened.
    var openApps: [String: Date?] = [:]
    var climbs: [String: Climb] = [:]
    var security: SecurityCheck?

    /// Nil when the screens show sample data.
    @ObservationIgnored let caretaker: Caretaker?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored var openPiece: @Sendable (StorageNode) -> StorageNode = { $0 }
    @ObservationIgnored var areas: [String: Totals] = [:]
    @ObservationIgnored var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var watchers: [UUID: Bool] = [:]
    @ObservationIgnored var lastLive: ContinuousClock.Instant?
    /// The time between two live readings.
    @ObservationIgnored var beat = Duration.seconds(2)
    /// Whether anyone can see a window or the menu bar panel. Nothing is read live for a hidden window.
    @ObservationIgnored var isSeen: () -> Bool = { ThisMac.isOnScreen }

    init(caretaker: Caretaker?, defaults: UserDefaults = .standard) {
        self.caretaker = caretaker
        self.defaults = defaults
        // Opens on another screen when asked to: `open LowTide.app --args -screen storage`
        if let name = defaults.string(forKey: "screen"), let chosen = Screen(rawValue: name) { screen = chosen }
    }

    var isDemo: Bool { caretaker == nil }

    /// Does the real work. With sample data, there's nothing to work on, so this says why nothing happens.
    func helper() -> Caretaker? {
        if caretaker == nil { notice = Notice(title: "This is sample data", detail: "LowTide was opened with made-up numbers, so there's nothing to change. Open it the normal way to see your own Mac.") }
        return caretaker
    }

    // MARK: Numbers for the screens, in GB

    var capacity: Double { space.capacity.gb }
    var used: Double { space.used.gb }
    var free: Double { space.available.gb }
    /// In the Trash, and freed later.
    var waiting: Double { records.filter(\.isWaiting).reduce(0) { $0 + $1.gb } }
    var nextFreeDate: Date? { records.compactMap { if case .waiting(let until) = $0.state { until } else { nil } }.min() }

    /// How fast the disk fills up, once there's a week of readings.
    var pace: Pace? {
        let freed = records.compactMap { record in record.freed.map { (date: $0, bytes: record.bytes) } }
        return Pace(usedHistory.filter { $0.date > .daysAgo(31) }, freed: freed)
    }
    var fullDate: Date? { isAlmostFull ? nil : pace?.fullDate(free: space.available) }
    /// So full that a date doesn't help any more.
    var isAlmostFull: Bool { space.available < 2_000_000_000 }

    /// One line about when the disk is full, or why that can't be said yet.
    var paceText: String {
        if isAlmostFull { return "Your disk is \(space.isFull ? "full" : "almost full"). Apps may not be able to save your work." }
        if let fullDate { return "At this pace your disk is full around \(fullDate.comingDay)." }
        guard let pace else { return "In a week, LowTide can say when your disk will be full." }
        return pace.perDay <= 10_000_000 ? "Your disk isn't filling up right now." : "At this pace you have years of room left."
    }

    var hasScanned: Bool { scan != .never && disk != nil }
    var isScanning: Bool { if case .scanning = scan { true } else { false } }

    // MARK: Starting up

    /// Shows the last scan, finishes old cleanups, and starts keeping records.
    func begin() async {
        guard let caretaker else { return }
        hasFullAccess = caretaker.around.hasFullAccess()
        neverTouch = caretaker.protected.map { ProtectedFolder(path: $0, bytes: 0) }
        if caretaker.lostProtected {
            notice = Notice(title: "Your “Never touch” list can't be read", detail: "LowTide doesn't know any more which folders you protected. Add them again under History before you clean.")
        }
        records = await caretaker.begin()
        // These come first, because the next steps may have to wait until someone answers a question from macOS.
        tasks["records"] = Task { await keepRecords() }
        listenToMacOS()
        await loadHistory()
        security = await Self.away { SecurityCheck.read(caretaker.around.tools) }
        guard scan == .never else { return }
        guard let found = await caretaker.savedFindings() else {
            // macOS reopened LowTide to give it access, in the middle of the first scan someone asked for.
            if scan == .never && hasFullAccess && defaults.bool(forKey: "askedForAccess") { startScan() }
            return
        }
        guard scan == .never else { return }
        show(found)
        scan = .done
        await loadHistory()
        if !refreshIfOld() { lookCloser() }
    }

    /// Runs work away from the main thread.
    @concurrent nonisolated static func away<T: Sendable>(_ work: @Sendable () -> T) async -> T { work() }

    // MARK: Scanning

    func startScan() {
        guard !isScanning, !isBusy, helper() != nil else { return }
        // Asks once, before the first scan, because macOS would otherwise ask about one folder after another.
        if !hasFullAccess && !defaults.bool(forKey: "askedForAccess") {
            defaults.set(true, forKey: "askedForAccess")
            sheet = .access
            return
        }
        let before = scan
        scan = .scanning(0, "Getting ready")
        tasks["quiet"]?.cancel()
        tasks["closer"]?.cancel()
        tasks["scan"] = Task {
            if let found = await look(quietly: false) {
                withAnimation(Motion.tide) {
                    show(found)
                    scan = .done
                }
                lookCloser()
                await loadHistory()
            } else {
                withAnimation(Motion.settle) { scan = before }
            }
        }
    }

    func stopScan() { tasks["scan"]?.cancel() }

    /// Scans again in the background, without changing what's on screen until it's done.
    func refresh() {
        guard hasScanned, !isScanning else { return }
        tasks["quiet"]?.cancel()
        tasks["quiet"] = Task {
            guard let found = await look(quietly: true), !Task.isCancelled else { return }
            withAnimation(Motion.settle) { show(found) }
            lookCloser()
            await loadHistory()
        }
    }

    /// One quiet scan a day keeps "What grew" going. It waits when the Mac is saving energy.
    @discardableResult
    func refreshIfOld() -> Bool {
        guard let lastChecked, lastChecked < .daysAgo(0.9), !ProcessInfo.processInfo.isLowPowerModeEnabled, !isBusy, !isScanning else { return false }
        refresh()
        return true
    }

    private func look(quietly: Bool) async -> Findings? {
        guard let caretaker else { return nil }
        let words = ScanWords(caretaker.around.places)
        return await caretaker.scan(quietly: quietly) { progress, now in
            if quietly { return }
            let text = now.isHeldUp ? "Waiting for your answer to the question from macOS" : words.text(for: now.place)
            Task { @MainActor in
                if case .scanning(let last, _) = self.scan { self.scan = .scanning(max(last, progress), text) }
            }
        }
    }

    /// Makes the lists again from the last scan, for example after an app was closed.
    func lookAgain() {
        guard let caretaker, hasScanned, !isScanning, !isBusy else { return }
        tasks["again"]?.cancel()
        tasks["again"] = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let found = await caretaker.lookAgain(), !Task.isCancelled, !isBusy, !isScanning else { return }
            show(found)
        }
    }

    /// Searches that read whole files or ask other tools.
    func lookCloser() {
        guard let caretaker else { return }
        tasks["closer"]?.cancel()
        isLookingCloser = true
        tasks["closer"] = Task {
            await caretaker.lookCloser(photosApp: usesPhotosApp) { group in await self.show(group) }
            if !Task.isCancelled { isLookingCloser = false }
        }
    }

    /// Puts new findings on the screens, and keeps what the person ticked.
    func show(_ found: Findings) {
        space = found.space
        hasFullAccess = found.hasFullAccess
        lastChecked = found.scanned
        everyday = merged(found.everyday, with: everyday)
        developer = merged(found.developer, with: developer)
        trashed = trashed.filter { $0.value > found.scanned }
        files = found.files.filter { trashed[$0.id] == nil }
        apps = found.apps
        areas = found.areas
        openPiece = found.open
        disk = found.disk
        neverTouch = neverTouch.map { ProtectedFolder(path: $0.path, bytes: found.protected[$0.path] ?? $0.bytes) }
    }

    private func show(_ group: JunkGroup) {
        withAnimation(Motion.settle) {
            if let index = everyday.firstIndex(where: { $0.id == group.id }) { everyday[index] = Self.keepingTicks(group, from: everyday[index]) }
            if let index = developer.firstIndex(where: { $0.id == group.id }) { developer[index] = Self.keepingTicks(group, from: developer[index]) }
        }
    }

    private func merged(_ new: [JunkGroup], with old: [JunkGroup]) -> [JunkGroup] {
        new.map { group in
            guard let before = old.first(where: { $0.id == group.id }) else { return group }
            // The slow searches haven't run yet for this scan, so their last answer stays a little longer.
            if Caretaker.slowGroups.contains(group.id) { return before }
            return Self.keepingTicks(group, from: before)
        }
    }

    private static func keepingTicks(_ group: JunkGroup, from old: JunkGroup) -> JunkGroup {
        var group = group
        let before = Dictionary(old.items.map { ($0.id, $0) }) { first, _ in first }
        for index in group.items.indices {
            guard let item = before[group.items[index].id], !item.isLocked, !group.items[index].isLocked else { continue }
            group.items[index].isOn = item.isOn
            // Which shots to keep may have been chosen by hand.
            if item.shots.map(\.id) == group.items[index].shots.map(\.id) { group.items[index] = item }
        }
        return group
    }

    // MARK: Over time

    func loadHistory() async {
        guard let journal = caretaker?.journal else { return }
        let areas = areas
        let (used, growth) = await Self.away {
            (journal.used(since: .daysAgo(366)), Dictionary(uniqueKeysWithValues: GrowthRange.allCases.map { ($0, Growth.changes($0, now: areas, journal: journal)) }))
        }
        usedHistory = used
        self.growth = growth
    }

    // MARK: Advice

    var unusedApps: [InstalledApp] { apps.filter { $0.isRemovable && $0.daysUnused ?? 0 >= 180 }.sorted { $0.bytes > $1.bytes } }

    var advice: [Advice] {
        guard hasScanned else { return [] }
        return Advice.list(groups: everyday + developer, running: running, climbs: climbs, unused: unusedApps, files: files, space: space, hasFullAccess: hasFullAccess)
    }

    func follow(_ advice: Advice) {
        switch advice.place {
        case .cleanup(let id): chosenGroup = id; screen = .cleanup
        case .developer(let id): chosenGroup = id; screen = .developer
        case .performance: screen = .performance
        case .unusedApps: appsTab = .unused; screen = .apps
        case .largeFiles: storageTab = .files; screen = .storage
        case .access: sheet = .access
        }
    }

    /// The list to open first on Cleanup or Developer.
    var chosenGroup: String?
}

/// Says in plain words which part of the disk is being read, without changing too quickly to follow.
nonisolated private final class ScanWords: @unchecked Sendable {
    private let lock = NSLock()
    private let folders: [(path: String, name: String)]
    private var shown = "Getting ready", changed = ContinuousClock.now

    init(_ places: Places) {
        folders = Area.flat.flatMap { area in area.paths.map { (places.expand($0), area.name) } }.sorted { $0.0.count > $1.0.count }
    }

    func text(for place: String) -> String {
        lock.withLock {
            guard changed.duration(to: .now) > .milliseconds(600) else { return shown }
            shown = folders.first { place.isInside($0.path) }?.name ?? shown
            changed = .now
            return shown
        }
    }
}

nonisolated extension Int64 {
    var gb: Double { Double(self) / 1e9 }
}

nonisolated extension InstalledApp {
    /// macOS keeps its own apps, such as Safari, where nobody can remove them.
    var isRemovable: Bool { app != nil }
    var daysUnused: Int? { bundle.opened.map { max(0, Int(Date.now.timeIntervalSince($0)) / 86_400) } }
}
