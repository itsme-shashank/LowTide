import Foundation
import Testing

struct DuplicatesTests {
    func copy(_ mac: FakeMac, _ from: String, _ to: String, clone: Bool = false, added: Double = 0) throws {
        try mac.make(mac.places.expand(to).parentPath)
        if clone { #expect(clonefile(mac.places.real(from), mac.places.real(to), 0) == 0) } else { try Data(contentsOf: mac.places.url(from)).write(to: mac.places.url(to)) }
        mac.age(to, changed: 5, opened: 5, added: added)
    }

    @Test func findsRealCopiesAndKeepsTheBestOne() throws {
        let mac = try FakeMac()
        try mac.file("~/Pictures/Trips/beach.mov", kb: 60_000, changed: 100)
        try copy(mac, "~/Pictures/Trips/beach.mov", "~/Downloads/beach.mov", added: 200)
        try copy(mac, "~/Pictures/Trips/beach.mov", "~/Pictures/Trips/beach copy.mov", added: 300)
        // Same size, same start and end, different in the middle.
        var almost = try Data(contentsOf: mac.places.url("~/Pictures/Trips/beach.mov"))
        almost[30_000_000] = 9
        try almost.write(to: mac.places.url("~/Documents/almost.mov"))
        // A Finder copy shares its space, so removing it frees nothing.
        try mac.file("~/Documents/big.zip", kb: 55_000)
        try copy(mac, "~/Documents/big.zip", "~/Downloads/big.zip", clone: true)
        // A second name for the same file.
        try mac.file("~/Documents/one.bin", kb: 3000)
        #expect(link(mac.places.real("~/Documents/one.bin"), mac.places.real("~/Documents/two.bin")) == 0)
        try mac.file("~/Library/Application Support/App/beach.mov", kb: 10)
        try mac.file("~/Documents/s.bin", kb: 2000)
        try copy(mac, "~/Documents/s.bin", "~/Downloads/s (1).bin")

        let group = try #require(Duplicates.find(mac.look()))
        #expect(group.items.map(\.name) == ["beach.mov", "1 more set"])
        #expect(group.items[0].note == "3 copies. The one in Pictures/Trips stays.")
        #expect(Set(group.items[0].removal.targets.map { mac.places.short($0.path) }) == ["~/Downloads/beach.mov", "~/Pictures/Trips/beach copy.mov"])
        #expect(abs(group.items[0].bytes - 120_000_000) < 200_000 && !group.items[0].isOn)
        #expect(group.items[1].removal.targets.map(\.path.lastPathName) == ["s (1).bin"])
        expectAllowed(group, mac)
    }

    @Test func neverRemovesTheLastCopy() async throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/a.mov", kb: 3000)
        try copy(mac, "~/Documents/a.mov", "~/Downloads/a.mov")
        let group = try #require(Duplicates.find(mac.look())), targets = group.items.flatMap { $0.removal.targets }
        #expect(targets.map(\.path.lastPathName) == ["a.mov"])
        // The copy that should stay was deleted, or replaced by another file, after the search.
        try FileManager.default.removeItem(at: mac.places.url("~/Documents/a.mov"))
        let record = await mac.cleaner().clean(title: "Duplicates", parts: [], batches: [Batch(targets: targets, approved: group.places)], protected: [], keep: true)
        #expect(mac.exists("~/Downloads/a.mov") && record?.skipped.map(\.why) == [.lastCopy])
        try mac.file("~/Documents/a.mov", kb: 3000)
        _ = await mac.cleaner().clean(title: "Duplicates", parts: [], batches: [Batch(targets: targets, approved: group.places)], protected: [], keep: true)
        #expect(mac.exists("~/Downloads/a.mov"))
    }

    @Test func noticesWhenTheCopyThatStaysWasEdited() async throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/a.mov", kb: 3000)
        try copy(mac, "~/Documents/a.mov", "~/Downloads/a.mov")
        let group = try #require(Duplicates.find(mac.look())), targets = group.items.flatMap { $0.removal.targets }
        // Same size and same file, but one byte is different now.
        let file = try FileHandle(forWritingTo: mac.places.url("~/Documents/a.mov"))
        try file.seek(toOffset: 1_500_000)
        try file.write(contentsOf: Data([1]))
        try file.close()
        let record = await mac.cleaner().clean(title: "Duplicates", parts: [], batches: [Batch(targets: targets, approved: group.places)], protected: [], keep: true)
        #expect(mac.exists("~/Downloads/a.mov") && record?.skipped.map(\.why) == [.lastCopy])
    }

    @Test func leavesCodeProjectsAlone() throws {
        let mac = try FakeMac()
        try mac.file("~/Code/app/ios/intro.mov", kb: 3000)
        try mac.make("~/Code/app/.git")
        try copy(mac, "~/Code/app/ios/intro.mov", "~/Code/app/android/intro.mov")
        try copy(mac, "~/Code/app/ios/intro.mov", "~/Downloads/intro.mov")
        #expect(Duplicates.find(mac.look())?.items.isEmpty == true, "both are needed to build the app")
        try copy(mac, "~/Code/app/ios/intro.mov", "~/Movies/intro.mov")
        #expect(Duplicates.find(mac.look())?.items.flatMap { $0.removal.targets }.map { mac.places.short($0.path) } == ["~/Downloads/intro.mov"])
    }

    @Test func leavesProtectedCopiesAlone() throws {
        let mac = try FakeMac()
        try mac.file("~/Downloads/keep/a.mov", kb: 3000)
        try copy(mac, "~/Downloads/keep/a.mov", "~/Documents/a.mov")
        #expect(Duplicates.find(mac.look(), protected: ["~/Downloads/keep"])?.items.isEmpty == true)
        #expect(Duplicates.find(mac.look(), isCancelled: { true }) == nil)
    }
}

struct SecurityTests {
    @Test func readsProtections() throws {
        let mac = try FakeMac(), fake = FakeTools()
        fake.answers = ["fdesetup status": "FileVault is On.\n", "spctl --status": "assessments enabled\n", "socketfilterfw --getglobalstate": "Firewall is disabled. (State = 0)\n"]
        try mac.make("/Library/Apple/System/Library/CoreServices/XProtect.bundle")
        let check = SecurityCheck.read(fake.tools, places: mac.places)
        #expect(check.on == 3 && check.off == [.firewall] && check.parts.count == 4)
        fake.answers = ["socketfilterfw --getglobalstate": "Firewall is enabled. (State = 2)\n"]
        let other = SecurityCheck.read(fake.tools, places: mac.places)
        #expect(other.parts[.firewall] == true && other.parts[.fileVault] == nil)
    }

    @Test func readsThisMacsProtections() { #expect(SecurityCheck.read().parts.count == 4) }

    @Test func noticesMissingAccess() throws {
        let mac = try FakeMac()
        #expect(!Access.isFull(mac.places), "nothing to try, so assume no access")
        try mac.file("~/.Trash/x")
        try mac.file("~/Library/Safari/History.db")
        #expect(Access.isFull(mac.places))
        chmod(mac.places.real("~/Library/Safari"), 0)
        defer { chmod(mac.places.real("~/Library/Safari"), 0o755) }
        #expect(!Access.isFull(mac.places))
    }
}

struct AdviceTests {
    func group(_ id: String, gb: Double, suggested: Bool, safety: Safety = .comesBack) -> JunkGroup {
        JunkGroup(id: id, name: id, symbol: "x", hue: .ocean, what: "", after: "They come back.", safety: safety, isSuggested: suggested, items: [JunkItem(id: id, name: "One", note: "", bytes: Int64(gb * 1e9), isOn: suggested, removal: .trash([]))])
    }

    @Test func putsUrgentThingsFirst() {
        let chrome = RunningApp(id: "chrome", name: "Chrome", path: nil, memory: 4_509_715_661, processor: 1, pids: [])
        let climb = Climb(from: 2_040_109_466, to: 4_509_715_661, since: .now.addingTimeInterval(-3 * 86_400 - 60))
        let list = Advice.list(groups: [group("caches", gb: 0.3, suggested: true), group("xcode", gb: 9, suggested: true), group("icloud", gb: 20, suggested: false), group("trash", gb: 50, suggested: false, safety: .goneForGood), group("logs", gb: 0.01, suggested: true)],
                               running: [chrome], climbs: ["chrome": climb], unused: [], files: [], space: nil, hasFullAccess: false)
        #expect(list.map(\.id) == ["climb/chrome", "group/xcode", "group/caches"])
        #expect(list[0].detail == "1.9 GB 3 days ago, 4.2 GB now. Quitting and reopening it helps.")
        #expect(list[1].place == .developer("xcode") && list[2].place == .cleanup("caches"))
    }

    @Test func staysCalmWhenThereIsNothing() {
        #expect(Advice.list(groups: [], running: [], climbs: [:], unused: [], files: [], space: nil, hasFullAccess: true).isEmpty)
        #expect(Advice.list(groups: [], running: [], climbs: [:], unused: [], files: [], space: nil, hasFullAccess: false).map(\.place) == [.access])
    }
}

struct WordsTests {
    @Test(arguments: [(0, "0 KB"), (300, "1 KB"), (4_200, "4 KB"), (999_400, "999 KB"), (1_500_000, "2 MB"), (640_000_000, "640 MB"), (999_600_000, "1.0 GB"), (9_840_000_000, "9.8 GB"), (412_600_000_000, "412.6 GB")])
    func writesSizes(bytes: Int64, text: String) { #expect(bytes.sizeText == text) }

    @Test(arguments: [(17_179_869_184, "16.0 GB"), (1_073_741_824, "1.0 GB"), (536_870_912, "512 MB")])
    func writesMemory(bytes: Int64, text: String) { #expect(bytes.memoryText == text) }

    @Test(arguments: [(0, "today"), (1, "yesterday"), (5, "5 days ago"), (21, "3 weeks ago"), (120, "4 months ago"), (400, "over a year ago"), (800, "2 years ago")])
    func writesTimes(days: Int, text: String) { #expect(ago(days) == text) }
}
