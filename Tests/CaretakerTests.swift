import Foundation
import Testing

nonisolated extension FakeMac {
    /// A small Mac with two apps and something for most lists.
    static func filled() throws -> FakeMac {
        let mac = try FakeMac()
        try mac.app("Music Box", "com.example.music")
        try mac.app("Notes Plus", "com.example.notes")
        try mac.file("~/Library/Caches/com.example.music/songs.bin", kb: 30_000)
        try mac.file("~/Library/Application Support/com.example.music/library.db", kb: 5000)
        try mac.file("~/Downloads/Music Box.dmg", kb: 40_000, changed: 30)
        try mac.file("~/Documents/Private/Notes Plus.dmg", kb: 40_000, changed: 30)
        try mac.file("~/Movies/holiday.mov", kb: 80_000, changed: 500)
        try mac.file("~/Library/Logs/Music Box/old.log", kb: 900, changed: 40)
        return mac
    }

    /// - Parameter readSpace: how full the pretend disk is. Without it, that never changes.
    func caretaker(isFull: Bool = true, open: Set<String> = [], readSpace: (@Sendable () -> DiskSpace?)? = nil) -> Caretaker {
        let space: Int64 = 500_000_000_000
        return Caretaker(.init(
            places: places, root: folder.path, tools: Tools(run: { _, _ in nil }, find: { _ in nil }), trashCan: FakeTrash(places: places), helpers: CleanupHelpers(isInCloud: { _ in false }, evict: { _ in }, removePhotos: { _ in }),
            isOpen: { open.contains($0) }, lastOpened: { _ in nil }, shownName: FakeMac.plainName,
            readSpace: readSpace ?? { DiskSpace(capacity: space, free: space - 500_000_000, available: space - 500_000_000, dataUsed: 450_000_000) }, hasFullAccess: { isFull }
        ))
    }
}

/// The whole way from a scan to a cleanup and back, the way the screens use it.
struct CaretakerTests {
    func filled() throws -> FakeMac { try .filled() }
    func caretaker(_ mac: FakeMac, isFull: Bool = true, open: Set<String> = []) -> Caretaker { mac.caretaker(isFull: isFull, open: open) }

    @Test func scansCleansAndPutsBack() async throws {
        let mac = try filled(), care = caretaker(mac), before = mac.contents
        nonisolated(unsafe) var steps: [Double] = []
        let found = try #require(await care.scan { step, _ in steps.append(step) })
        #expect(steps.allSatisfy { $0 >= 0 && $0 <= 0.97 })
        #expect(found.everyday.map(\.id) == ["caches", "installers", "leftovers", "logs", "icloud", "duplicates", "photos", "mail", "browser", "trash"])
        #expect(found.developer.map(\.id) == ["xcode", "android", "packages", "models", "docker", "simulators", "projects", "agents"])
        #expect(found.everyday[0].items.map(\.name) == ["Music Box"] && found.everyday[1].items.map(\.name) == ["Music Box.dmg"])
        #expect(found.files.map(\.name) == ["holiday.mov"])
        #expect(found.apps.map(\.name) == ["Music Box", "Notes Plus"])
        #expect(found.disk.children.contains { $0.id == "area:photos" } && found.areas["downloads"]?.bytes ?? 0 > 39_000_000)

        // Clean everything that's ticked, then put it back.
        let plan = CleanupPlan(found.everyday + found.developer)
        #expect(plan.groups.map(\.id) == ["caches", "installers", "logs"])
        let made = await care.clean(plan, keep: true) { _ in }
        #expect(made.count == 1 && made[0].isWaiting && made[0].skipped.isEmpty)
        #expect(abs(made[0].bytes - made[0].estimated) <= made[0].estimated / 20, "promised and measured within 5%")
        let after = try #require(await care.scan())
        #expect(CleanupPlan(after.everyday + after.developer).groups.isEmpty, "nothing left to clean")
        #expect(after.everyday.last?.items.isEmpty == true, "what LowTide put in the Trash isn't offered again")
        _ = await care.cleaner.putBack(made[0].id)
        #expect(mac.contents == before)
    }

    @Test func remembersTheLastScan() async throws {
        let mac = try filled(), care = caretaker(mac)
        #expect(await care.savedFindings() == nil)
        let found = try #require(await care.scan())
        let again = try #require(await caretaker(mac).savedFindings())
        #expect(again.everyday == found.everyday && again.files == found.files && again.disk == found.disk)
        #expect(abs(again.scanned.timeIntervalSince(found.scanned)) < 1)
        // The daily record is there for "What grew".
        #expect(care.journal.areas(daysAgo: 0)?.sizes["downloads"] == found.areas["downloads"]?.bytes)
        #expect(care.journal.used(since: .now.addingTimeInterval(-3600)).map(\.bytes) == [500_000_000])
    }

    @Test func neverOffersProtectedFolders() async throws {
        let mac = try filled(), care = caretaker(mac)
        try mac.file("~/Downloads/Keep/Notes Plus.dmg", kb: 40_000, changed: 30)
        var found = try #require(await care.scan())
        #expect(found.everyday[1].items.count == 2)
        #expect(care.protect(["~/Downloads/Keep", "~/Movies"]))
        found = try #require(await care.lookAgain())
        #expect(found.everyday[1].items.map(\.name) == ["Music Box.dmg"] && found.files.isEmpty)
        #expect(found.protected["~/Movies"] ?? 0 > 79_000_000)
        #expect(await care.trash([("~/Movies/holiday.mov", 1)].map { (mac.places.expand($0.0), $0.1) }, title: "x", parts: [])?.skipped.map(\.why) == [.protectedByYou])
        #expect(caretaker(mac).protected == ["~/Downloads/Keep", "~/Movies"], "still there after a restart")
    }

    @Test func staysOutOfHiddenFoldersWithoutAccess() async throws {
        let mac = try filled()
        try mac.file("~/Library/Containers/com.example.notes/Data/big.db", kb: 60_000)
        try mac.file("~/Library/Safari/History.db", kb: 60_000)
        let found = try #require(await caretaker(mac, isFull: false).scan()), full = try #require(await caretaker(mac).scan())
        #expect((full.areas["library"]?.bytes ?? 0) - (found.areas["library"]?.bytes ?? 0) > 119_000_000)
        #expect(!found.hasFullAccess && found.disk.children.contains { $0.action == .access })
    }

    @Test func stopsWhenAsked() async throws {
        let mac = try filled(), care = caretaker(mac)
        let task = Task { await care.scan() }
        task.cancel()
        #expect(await task.value == nil)
    }

    @Test func looksCloserAfterwards() async throws {
        let mac = try filled(), care = caretaker(mac)
        try Data(contentsOf: mac.places.url("~/Movies/holiday.mov")).write(to: mac.places.url("~/Downloads/holiday.mov"))
        _ = await care.scan()
        actor Box { var groups: [JunkGroup] = []; func add(_ group: JunkGroup) { groups.append(group) } }
        let box = Box()
        await care.lookCloser { await box.add($0) }
        let groups = await box.groups
        #expect(Set(groups.map(\.id)) == Set(Caretaker.slowGroups))
        #expect(groups.first { $0.id == "duplicates" }?.items.map(\.name) == ["holiday.mov"])
    }

    @Test func clearsAndUninstallsApps() async throws {
        let mac = try filled(), care = caretaker(mac), before = mac.contents
        let app = try #require(await care.scan()?.apps.first)
        let cleared = try #require(await care.clear(app, everything: false))
        #expect(!mac.exists("~/Library/Caches/com.example.music") && mac.exists("~/Library/Application Support/com.example.music/library.db"))
        _ = await care.cleaner.putBack(cleared.id)
        let reset = try #require(await care.clear(app, everything: true))
        #expect(!mac.exists("~/Library/Application Support/com.example.music") && mac.exists("/Applications/Music Box.app"))
        _ = await care.cleaner.putBack(reset.id)
        let gone = try #require(await care.uninstall(app))
        #expect(!mac.exists("/Applications/Music Box.app") && gone.isWaiting)
        _ = await care.cleaner.putBack(gone.id)
        #expect(mac.contents == before)
    }

    @Test func skipsListsThatAreTooSmallToMatter() async throws {
        let mac = try filled()
        try mac.file("~/Library/Preferences/com.gone.app.plist", kb: 8, changed: 400)
        #expect(Everyday.leftovers(mac.look()).items.count == 1)
        #expect(try #require(await caretaker(mac).scan()).everyday[2].items.isEmpty)
    }

    @Test func neverOffersToUninstallItself() async throws {
        let mac = try filled(), care = caretaker(mac)
        var around = care.around
        around.ownID = "com.example.notes"
        let found = try #require(await Caretaker(around).scan())
        #expect(found.apps.map(\.name) == ["Music Box"])
    }

    @Test func noticesALeak() async throws {
        let mac = try filled(), care = caretaker(mac), now = Date.now
        for minute in stride(from: 6 * 60, through: 0, by: -10) {
            let bytes = 1_000_000_000 + Int64(360 - minute) * 6_000_000
            care.journal.note(memory: [("com.leaky", "Leaky", bytes), ("com.calm", "Calm", 2_000_000_000)], at: now.addingTimeInterval(-Double(minute) * 60))
        }
        let running = [RunningApp(id: "com.leaky", name: "Leaky", path: nil, memory: 3_100_000_000, processor: 0, pids: []), RunningApp(id: "com.calm", name: "Calm", path: nil, memory: 2_000_000_000, processor: 0, pids: [])]
        #expect(care.climbs(running, opened: [:]).keys.sorted() == ["com.leaky"])
        #expect(care.climbs(running, opened: ["com.leaky": now.addingTimeInterval(-600)]).isEmpty, "it was just opened again")
    }
}
