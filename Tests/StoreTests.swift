import AppKit
import Testing

/// What happens behind the buttons: the same steps as on the screens, on a pretend Mac.
struct StoreTests {
    /// Settings that are gone after the test.
    nonisolated private final class ShortMemory: UserDefaults, @unchecked Sendable {
        private var values: [String: Any] = [:]
        override func object(forKey key: String) -> Any? { values[key] }
        override func string(forKey key: String) -> String? { values[key] as? String }
        override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func set(_ value: Bool, forKey key: String) { values[key] = value }
    }

    /// A store whose free space goes up when files really leave the pretend Mac.
    private func store(_ mac: FakeMac, isFull: Bool = true, open: Set<String> = []) -> AppStore {
        let folder = mac.folder.path, capacity: Int64 = 500_000_000_000
        return AppStore(caretaker: mac.caretaker(isFull: isFull, open: open) {
            let used = 100_000_000_000 + (DiskScanner(start: folder).run()?.totals[0].bytes ?? 0)
            return DiskSpace(capacity: capacity, free: capacity - used, available: capacity - used, dataUsed: used)
        }, defaults: ShortMemory(suiteName: nil)!)
    }

    /// Waits until the scans that are running, and what they start, are done.
    private func settle(_ store: AppStore) async {
        for task in ["scan", "quiet", "again", "closer"] { await store.tasks[task]?.value }
    }

    private func scanned(_ mac: FakeMac, open: Set<String> = []) async -> AppStore {
        let store = store(mac, open: open)
        store.startScan()
        await settle(store)
        return store
    }

    // MARK: Scanning

    @Test func asksForAccessOnceAndThenScans() async throws {
        let mac = try FakeMac.filled(), store = store(mac, isFull: false)
        store.hasFullAccess = false
        store.startScan()
        #expect(store.scan == .never && store.sheet?.id == "access")
        store.sheet = nil
        store.startScan()
        #expect(store.isScanning && store.sheet == nil, "it asks only once")
        await settle(store)
        #expect(store.scan == .done && store.hasScanned && !store.hasFullAccess && !store.isLookingCloser)
        #expect(store.advice.contains { $0.place == .access })
        #expect(store.lastChecked != nil && store.growth[.month]?.source == .newFiles)
    }

    /// macOS quits and reopens an app when it gets Full Disk Access.
    @Test(arguments: [true, false]) func scansByItselfOnceItHasAccess(isFull: Bool) async throws {
        let mac = try FakeMac.filled(), store = store(mac, isFull: isFull)
        store.defaults.set(true, forKey: "askedForAccess")
        await store.begin()
        #expect(store.isScanning == isFull, "without access, the person chooses")
        await settle(store)
        #expect(store.hasScanned == isFull && store.sheet == nil)
        for task in store.tasks.values { task.cancel() }
    }

    @Test func stopsAScan() async throws {
        let mac = try FakeMac.filled(), store = store(mac)
        store.startScan()
        store.stopScan()
        await settle(store)
        #expect(store.scan == .never && store.disk == nil)
    }

    @Test func showsTheLastScanAfterARestart() async throws {
        let mac = try FakeMac.filled(), first = await scanned(mac), store = store(mac)
        #expect(!store.hasScanned)
        await store.begin()
        #expect(store.scan == .done && store.files.map(\.name) == ["holiday.mov"] && store.everyday.map(\.id) == first.everyday.map(\.id))
        #expect(store.usedHistory.count == 1 && store.security != nil)
        for task in store.tasks.values { task.cancel() }
    }

    // MARK: Cleaning

    @Test func cleansWhatIsTickedAndPutsItBack() async throws {
        let mac = try FakeMac.filled(), before = mac.contents, store = await scanned(mac)
        #expect(abs(store.ticked(.everything) - 0.0709) < 0.001)
        store.everyday[1].items[0].isOn = false
        var steps: [Double] = []
        let made = await store.clean(.everything, keep: true, includeGoneForGood: false) { steps.append($0) }
        #expect(made.count == 1 && store.records == made && !store.isBusy)
        #expect(!mac.exists("~/Library/Caches/com.example.music") && mac.exists("~/Downloads/Music Box.dmg"))
        #expect(abs(store.waiting - 0.0309) < 0.001 && store.nextFreeDate != nil)

        await settle(store)
        #expect(steps.last == 1 && store.everyday[0].items.isEmpty)
        #expect(store.everyday[1].items.map(\.isOn) == [false], "still unticked after the next scan")

        await store.putBack(made[0])
        #expect(mac.contents == before && store.waiting == 0 && store.records[0].state == .putBack && store.notice == nil)
        await settle(store)
        #expect(store.everyday[0].items.map(\.name) == ["Music Box"], "it's offered again")
    }

    @Test func tellsWhereNewerVersionsWent() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac)
        let made = await store.clean(.everyday, keep: true, includeGoneForGood: false) { _ in }
        try mac.file("~/Library/Caches/com.example.music/new.bin", kb: 5)
        await store.putBack(made[0])
        #expect(store.notice?.title == "The newer versions are in the Trash" && store.notice?.detail.hasPrefix("Music Box had made newer files since") == true)
        #expect(!mac.exists("~/Library/Caches/com.example.music/new.bin") && store.records[0].state == .putBack)
        await settle(store)
    }

    @Test func freesSpaceWhenAsked() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac), free = store.free
        let made = await store.clean(.everyday, keep: true, includeGoneForGood: false) { _ in }
        #expect(abs(store.free - free) < 0.001, "the Trash still takes up the space")
        await store.freeNow([made[0].id])
        #expect(abs(store.free - free - 0.0709) < 0.001 && store.records[0].state == .freed && store.waiting == 0)
        await settle(store)
    }

    @Test func tellsWhichAppIsInTheWay() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac, open: ["com.example.music"])
        #expect(store.everyday[0].items[0].lock == "Quit Music Box first." && store.everyday[0].ticked == 0)
        #expect(store.reasons([.init(path: "~/Library/Caches/com.example.music", why: .inUse)]) == "Music Box: The app is open.")
        #expect(store.reasons([.init(path: "/a", why: .changed), .init(path: "/b", why: .changed), .init(path: "/c", why: .missing)]) == "2 items: Changed since the scan.\nc: Already gone.")
    }

    // MARK: Files, folders and apps

    @Test func movesLargeFilesToTheTrashAndBack() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac), before = mac.contents
        await store.trash(store.files)
        #expect(store.files.isEmpty && !mac.exists("~/Movies/holiday.mov") && store.records[0].title == "holiday.mov")
        await settle(store)
        #expect(store.files.isEmpty && store.trashed.isEmpty)
        await store.putBack(store.records[0])
        await settle(store)
        #expect(mac.contents == before && store.files.map(\.name) == ["holiday.mov"])
    }

    @Test func tellsWhenTheProtectedFoldersAreLost() async throws {
        let mac = try FakeMac.filled(), store = store(mac)
        await store.begin()
        #expect(store.notice == nil)
        try mac.file("~/Library/Application Support/LowTide/never-touch.json", text: "{ broken")
        let after = self.store(mac)
        await after.begin()
        #expect(after.notice?.title.contains("Never touch") == true)
        after.protect(["~/Movies"])
        let again = self.store(mac)
        await again.begin()
        #expect(again.notice == nil && again.neverTouch.map(\.path) == ["~/Movies"])
        for task in [store, after, again].flatMap(\.tasks.values) { task.cancel() }
    }

    @Test func leavesProtectedFoldersAlone() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac), files = store.files
        store.protect(["~/Movies"])
        await settle(store)
        #expect(store.files.isEmpty && store.neverTouch.map(\.bytes).first ?? 0 > 79_000_000)
        await store.trash(files)
        #expect(mac.exists("~/Movies/holiday.mov") && store.records.isEmpty)
        #expect(store.notice?.title == "Nothing was moved" && store.notice?.detail == "holiday.mov: In a folder you protect.")
        store.stopProtecting(store.neverTouch[0])
        await settle(store)
        #expect(store.files.count == 1)
    }

    @Test func uninstallsAnAppAndPutsItBack() async throws {
        let mac = try FakeMac.filled(), store = await scanned(mac), before = mac.contents
        let app = try #require(store.apps.first { $0.name == "Music Box" })
        #expect(app.isRemovable && app.daysUnused == nil && store.unusedApps.isEmpty)
        await store.uninstall(app)
        #expect(store.apps.map(\.name) == ["Notes Plus"] && !mac.exists("/Applications/Music Box.app") && store.notice == nil)
        await settle(store)
        await store.putBack(store.records[0])
        await settle(store)
        #expect(mac.contents == before && store.apps.count == 2)
        await store.clear(try #require(store.apps.first { $0.name == "Music Box" }), everything: false)
        #expect(!mac.exists("~/Library/Caches/com.example.music") && mac.exists("~/Library/Application Support/com.example.music/library.db"))
        await settle(store)
    }

    @Test func opensTheRightScreenForAdvice() throws {
        let store = AppStore.demo()
        #expect(store.advice.map(\.place) == [.performance, .developer("xcode"), .cleanup("caches")])
        store.follow(store.advice[1])
        #expect(store.screen == .developer && store.chosenGroup == "xcode")
        store.follow(store.advice[0])
        #expect(store.screen == .performance)
    }

    // MARK: Live readings

    @Test func readsOnlyWhileSomeoneCanSee() async throws {
        let mac = try FakeMac.filled(), store = store(mac)
        var isSeen = false, timesAsked = 0
        store.isSeen = { timesAsked += 1; return isSeen }
        store.beat = .milliseconds(50)
        store.listenToMacOS()
        let performance = Task { await store.watch(apps: true) }
        await until { timesAsked >= 5 }
        #expect(timesAsked >= 5 && store.watchers.count == 1 && store.processor.isEmpty && store.running.isEmpty, "the window is hidden")

        store.beat = .seconds(60)
        try await Task.sleep(for: .milliseconds(200))
        isSeen = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        await until { !store.running.isEmpty }
        #expect(store.processor.count == 1 && store.now.memoryUsed > 0 && !store.running.isEmpty, "fresh numbers when it shows up")
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.processor.count == 1, "not twice in a row")
        performance.cancel()
        await until { store.watchers.isEmpty }
        #expect(store.watchers.isEmpty)
        store.tasks["live"]?.cancel()
    }

    @Test func keepsReadingUntilTheScreenIsLeft() async throws {
        let mac = try FakeMac.filled(), store = store(mac)
        store.isSeen = { true }
        store.beat = .milliseconds(50)
        let overview = Task { await store.watch() }, panel = Task { await store.watch(apps: true) }
        await until { store.processor.count > AppStore.kept - 1 && !store.running.isEmpty }
        #expect(store.processor.count == AppStore.kept && store.download.count == AppStore.kept, "only as many as the charts show")
        overview.cancel()
        await until { store.watchers.count == 1 }
        #expect(store.tasks["live"] != nil)
        panel.cancel()
        await until { store.tasks["live"] == nil }
        #expect(store.watchers.isEmpty && store.tasks["live"] == nil)
    }

    /// Waits for something that happens a moment later, for ten seconds at most.
    private func until(_ isTrue: () -> Bool) async {
        for _ in 0..<1000 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Sample data

    @Test func sampleDataAddsUp() {
        let store = AppStore.demo()
        #expect(abs((store.disk?.gb ?? 0) - store.used) < 0.05, "the map shows all the used space")
        #expect(abs((store.disk?.children.reduce(0) { $0 + $1.gb } ?? 0) - store.used) < 0.05)
        #expect(store.running.reduce(0) { $0 + $1.memory } < store.now.memoryUsed)
        #expect(store.fullDate != nil && store.unusedApps.count == 4)
        #expect(store.apps.reduce(0) { $0 + $1.appBytes }.gb < 78.9, "the apps fit in the Applications piece")
    }

    @Test func sampleDataOnlyActs() async {
        let store = AppStore.demo(), before = store.records.count, free = store.free
        let made = await store.clean(.everything, keep: true, includeGoneForGood: false) { _ in }
        #expect(made.count == 1 && store.records.count == before + 1 && store.ticked(.everything) == 0 && store.notice == nil)
        await store.freeNow([made[0].id])
        #expect(store.free > free + 39)
        store.startScan()
        #expect(store.scan == .done && store.notice?.title == "This is sample data")
        store.notice = nil
        await store.uninstall(store.apps[0])
        #expect(store.apps.count == 11 && store.notice != nil)
    }
}
