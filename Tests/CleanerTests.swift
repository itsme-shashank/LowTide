import Foundation
import os
import Testing

/// A Trash inside the pretend Mac.
nonisolated struct FakeTrash: TrashCan {
    let places: Places
    func put(_ item: URL) throws -> URL {
        let trash = places.url("~/.Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        var place = trash.appendingPathComponent(item.lastPathComponent), copy = 2
        while FileManager.default.fileExists(atPath: place.path) {
            place = trash.appendingPathComponent("\(item.lastPathComponent) \(copy)")
            copy += 1
        }
        try FileManager.default.moveItem(at: item, to: place)
        return place
    }
}

nonisolated extension FakeMac {
    func cleaner(isOpen: @escaping @Sendable (String) -> Bool = { _ in false }) -> Cleaner {
        Cleaner(places: places, trashCan: FakeTrash(places: places), isOpen: isOpen)
    }
    func target(_ path: String, app: String? = nil) throws -> Target {
        let target = Target(path, bytes: scan().totals(at: places.expand(path))?.bytes, app: app, in: places)
        return try #require(target)
    }
    /// Everything except LowTide's own files and the Trash.
    var contents: [String] { listing().filter { !$0.contains("Application Support") && !$0.contains(".Trash") } }
}

struct CleanerTests {
    let caches = ["~/Library/Caches/*"]

    func filled() throws -> FakeMac {
        let mac = try FakeMac()
        try mac.file("~/Library/Caches/com.music/a/song.bin", kb: 3000)
        try mac.file("~/Library/Caches/com.music/b.db", kb: 20)
        try mac.file("~/Library/Caches/com.chat/images.bin", kb: 900)
        try mac.file("~/Library/Caches/com.keep/keep.bin", kb: 50)
        try mac.file("~/Documents/thesis.txt", kb: 10)
        return mac
    }

    @Test func cleansAndPutsBackExactly() async throws {
        let mac = try filled(), before = mac.contents, cleaner = mac.cleaner()
        let targets = try [mac.target("~/Library/Caches/com.music"), mac.target("~/Library/Caches/com.chat")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))

        #expect(!mac.exists("~/Library/Caches/com.music") && !mac.exists("~/Library/Caches/com.chat"))
        #expect(mac.exists("~/Library/Caches/com.keep/keep.bin") && mac.exists("~/Documents/thesis.txt"))
        #expect(record.isWaiting && record.itemCount == 3 && record.skipped.isEmpty)
        #expect(record.bytes == record.estimated)
        #expect(record.items.allSatisfy { FileManager.default.fileExists(atPath: $0.now ?? "") })

        // Finder writes this when someone looks inside.
        try mac.file("~/.Trash/\((record.folder ?? "").lastPathName)/Home/.DS_Store", kb: 6)
        let after = try #require(await cleaner.putBack(record.id))
        #expect(after.state == .putBack && after.skipped.isEmpty && after.replaced.isEmpty)
        #expect(mac.contents == before)
        #expect(mac.listing(of: "~/.Trash").isEmpty)
    }

    @Test func freesOnlyWhatItMoved() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        try mac.file("~/.Trash/someone's photo.jpg", kb: 40)
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: caches)], protected: [], keep: true))
        await cleaner.freeNow(record.id)
        #expect(mac.listing(of: "~/.Trash").count == 1 && mac.exists("~/.Trash/someone's photo.jpg"))
        #expect(await cleaner.records.first?.state == .freed)
        #expect(await cleaner.putBack(record.id) == nil)
    }

    @Test func freesSpaceStraightAway() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        // Read-only folders and locked files, like Go's package cache.
        try mac.file("~/Library/Caches/com.music/deep/locked.bin", kb: 100)
        lchflags(mac.places.real("~/Library/Caches/com.music/deep/locked.bin"), UInt32(UF_IMMUTABLE))
        chmod(mac.places.real("~/Library/Caches/com.music/deep"), 0o555)
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: caches)], protected: [], keep: false))
        #expect(record.state == .freed && record.bytes > 3_000_000)
        #expect(!mac.exists("~/Library/Caches/com.music") && !mac.exists("~/.Trash"))
        #expect(mac.listing(of: "~/Library/Application Support/LowTide/Cleanups").isEmpty)
        #expect(mac.exists("~/Library/Caches/com.chat/images.bin"))
    }

    @Test func freesAfterSevenDaysByItself() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        try mac.file("~/.Trash/other.bin")
        let targets = try [mac.target("~/Library/Caches/com.music")]
        _ = await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true)
        #expect(await cleaner.tidy(now: .now.addingTimeInterval(6.9 * 86_400)).first?.isWaiting == true)
        #expect(await cleaner.tidy(now: .now.addingTimeInterval(7.1 * 86_400)).first?.state == .freed)
        #expect(mac.listing(of: "~/.Trash").count == 1)
    }

    @Test func noticesWhenTheTrashWasEmptied() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        let targets = try [mac.target("~/Library/Caches/com.music")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        try FileManager.default.removeItem(atPath: #require(record.folder))
        #expect(await cleaner.tidy().first?.state == .freed)
    }

    /// Someone emptied the Trash and then threw away other things with the same names. Those aren't LowTide's to remove.
    @Test func leavesThingsThatTookTheNameInTheTrash() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        try mac.file("~/Downloads/trip.mov", kb: 30)
        try mac.file("~/Downloads/party.mov", kb: 30)
        let caches = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: caches)], protected: [], keep: true))
        func film(_ name: String) async throws -> CleanupRecord {
            try #require(await cleaner.trash(title: name, parts: [], batch: Batch(targets: [mac.target("~/Downloads/" + name)], approved: ["~/Downloads/**"]), protected: []))
        }
        let trip = try await film("trip.mov"), party = try await film("party.mov")
        let folder = try #require(caches.folder), files = FileManager.default
        for path in [folder, mac.places.real("~/.Trash/trip.mov"), mac.places.real("~/.Trash/party.mov")] { try files.moveItem(atPath: path, toPath: path + " (away)") }
        try mac.file("~/.Trash/\(folder.lastPathName)/someone's own.txt", text: "mine")
        for name in ["trip.mov", "party.mov"] { try mac.file("~/.Trash/" + name, text: "another one") }

        let back = try #require(await cleaner.putBack(trip.id))
        #expect(back.skipped.map(\.why) == [.missing] && back.state == .freed && !mac.exists("~/Downloads/trip.mov"), "it doesn't claim that it's back")
        await cleaner.freeNow(party.id)
        #expect(await cleaner.tidy().allSatisfy { $0.state == .freed })
        #expect(mac.exists("~/.Trash/\(folder.lastPathName)/someone's own.txt") && mac.exists("~/.Trash/trip.mov") && mac.exists("~/.Trash/party.mov"))
    }

    @Test func neverPutsBackThroughALink() async throws {
        let mac = try filled(), cleaner = mac.cleaner(), files = FileManager.default
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: caches)], protected: [], keep: true))
        try files.moveItem(at: mac.places.url("~/Library/Caches"), to: mac.places.url("~/Library/Old Caches"))
        try files.createSymbolicLink(at: mac.places.url("~/Library/Caches"), withDestinationURL: mac.places.url("~/Documents"))
        let after = try #require(await cleaner.putBack(record.id))
        #expect(after.isWaiting && after.skipped.map(\.why) == [.isLink] && !mac.exists("~/Documents/com.music"))
        // With the real folder in its place again, it works.
        try files.removeItem(at: mac.places.url("~/Library/Caches"))
        try files.moveItem(at: mac.places.url("~/Library/Old Caches"), to: mac.places.url("~/Library/Caches"))
        #expect(await cleaner.putBack(record.id)?.state == .putBack && mac.exists("~/Library/Caches/com.music/b.db"))
    }

    @Test func swapsWhenTheAppMadeANewFolder() async throws {
        let mac = try filled(), before = mac.contents, cleaner = mac.cleaner()
        let targets = try [mac.target("~/Library/Caches/com.music")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        try mac.file("~/Library/Caches/com.music/new.bin", kb: 7)
        let after = await cleaner.putBack(record.id)
        #expect(after?.state == .putBack && after?.replaced == ["/Users/tester/Library/Caches/com.music"])
        #expect(mac.contents == before)
        #expect(mac.listing(of: "~/.Trash").contains { $0.contains("new.bin 7000") })
    }

    @Test func keepsTheNewerOneWhenTheOlderCannotReturn() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: caches)], protected: [], keep: true))
        try mac.file("~/Library/Caches/com.music/new.bin", kb: 7)
        let place = try #require(record.items.first?.now)
        lchflags(place, UInt32(UF_IMMUTABLE))
        let refused = try #require(await cleaner.putBack(record.id))
        #expect(refused.isWaiting && refused.skipped.map(\.why) == [.needsFinder] && refused.replaced.isEmpty)
        #expect(mac.exists("~/Library/Caches/com.music/new.bin") && !mac.exists("~/Library/Caches/com.music/b.db"))
        lchflags(place, 0)
        #expect(await cleaner.putBack(record.id)?.replaced.count == 1 && mac.exists("~/Library/Caches/com.music/b.db"))
    }

    /// Its folder in the Trash can hold more than the cleanup: newer versions an app made since, and what someone dropped there.
    @Test func freeingLeavesTheRestOfItsFolder() async throws {
        let mac = try filled(), isOpen = OSAllocatedUnfairLock(initialState: false)
        let cleaner = mac.cleaner { $0 == "com.chat" && isOpen.withLock { $0 } }
        let targets = try [mac.target("~/Library/Caches/com.music"), mac.target("~/Library/Caches/com.chat", app: "com.chat")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        try mac.file("~/Library/Caches/com.music/new.bin", text: "newer")
        isOpen.withLock { $0 = true }
        #expect(await cleaner.putBack(record.id)?.items.map(\.app) == ["com.chat"])
        try mac.file("~/.Trash/\((record.folder ?? "").lastPathName)/letter.txt", text: "mine")

        #expect(await cleaner.tidy(now: .now.addingTimeInterval(8 * 86_400)).first?.state == .freed)
        let left = mac.listing(of: "~/.Trash").joined(separator: "\n")
        #expect(left.contains("new.bin") && left.contains("letter.txt") && !left.contains("images.bin") && !left.contains(".lowtide.json"))
        #expect(left.components(separatedBy: "About this folder.txt").count == 2, "only the note about the newer versions is left")
    }

    @Test func keepsBothWhenAFileTookTheName() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        try mac.file("~/Downloads/trip.mov", text: "the old one")
        let record = try #require(await cleaner.trash(title: "trip.mov", parts: [], batch: Batch(targets: [mac.target("~/Downloads/trip.mov")], approved: ["~/Downloads/**"]), protected: []))
        #expect(!mac.exists("~/Downloads/trip.mov") && mac.exists("~/.Trash/trip.mov"))
        try mac.file("~/Downloads/trip.mov", text: "the new one")
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(try String(contentsOfFile: mac.places.real("~/Downloads/trip.mov"), encoding: .utf8) == "the new one")
        #expect(try String(contentsOfFile: mac.places.real("~/Downloads/trip (put back).mov"), encoding: .utf8) == "the old one")
    }

    @Test func recoversFromACrash() async throws {
        let mac = try filled(), before = mac.contents
        let targets = try [mac.target("~/Library/Caches/com.music"), mac.target("~/Library/Caches/com.chat")]
        do {
            // A Trash that never answers stands in for a crash after the files moved.
            nonisolated struct Broken: TrashCan { func put(_ item: URL) throws -> URL { throw CocoaError(.fileWriteUnknown) } }
            let cleaner = Cleaner(places: mac.places, trashCan: Broken())
            let failed = await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true)
            #expect(failed?.bytes == 0 && mac.contents == before)
        }
        // Now a real cut: the list is written and only the first item moved.
        let staging = mac.places.support.path + "/Cleanups/LowTide cleanup test"
        var record = CleanupRecord(title: "Caches", estimated: 0, bytes: 0, itemCount: 0, parts: [], state: .waiting(until: .now.addingTimeInterval(86_400)))
        record.items = targets.map { .init(from: $0.path, now: staging + "/Home" + $0.path.dropFirst(mac.places.home.count), bytes: $0.bytes, fileID: $0.fileID) }
        try FileManager.default.createDirectory(atPath: staging + "/Home/Library/Caches", withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: URL(fileURLWithPath: staging + "/.lowtide.json"))
        try FileManager.default.moveItem(atPath: mac.places.real("~/Library/Caches/com.music"), toPath: staging + "/Home/Library/Caches/com.music")

        // And one from another time, with a file that isn't on its list, and one that's empty.
        for name in ["other", "empty"] {
            var old = record
            old.id = UUID()
            try mac.make("~/Library/Application Support/LowTide/Cleanups/LowTide cleanup \(name)")
            old.items = [.init(from: "/Users/tester/x", now: staging + " gone/x", bytes: 1, fileID: 1)]
            try JSONEncoder().encode(old).write(to: mac.places.url("~/Library/Application Support/LowTide/Cleanups/LowTide cleanup \(name)/.lowtide.json"))
        }
        try mac.file("~/Library/Application Support/LowTide/Cleanups/LowTide cleanup other/Home/letter.txt", text: "keep me")

        let cleaner = mac.cleaner()
        await cleaner.recover()
        #expect(mac.exists("~/.Trash/LowTide cleanup other/Home/letter.txt") && !mac.exists("~/.Trash/LowTide cleanup empty"))
        #expect(mac.listing(of: "~/Library/Application Support/LowTide/Cleanups").isEmpty)
        #expect(await cleaner.records.count == 1)
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(mac.contents == before)
    }

    /// The Trash can't be used, and an app was opened just then, so its files can't go back either.
    @Test func losesNothingWhenItCanGoNeitherWay() async throws {
        let mac = try filled(), before = mac.contents, isOpen = OSAllocatedUnfairLock(initialState: false)
        nonisolated struct Broken: TrashCan {
            let isOpen: OSAllocatedUnfairLock<Bool>
            func put(_ item: URL) throws -> URL { isOpen.withLock { $0 = true }; throw CocoaError(.fileWriteUnknown) }
        }
        let cleaner = Cleaner(places: mac.places, trashCan: Broken(isOpen: isOpen)) { $0 == "com.music" && isOpen.withLock { $0 } }
        let targets = try [mac.target("~/Library/Caches/com.music", app: "com.music"), mac.target("~/Library/Caches/com.chat", app: "com.chat")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        #expect(mac.exists("~/Library/Caches/com.chat/images.bin") && !mac.exists("~/Library/Caches/com.music"))
        #expect(record.isWaiting && record.items.map(\.app) == ["com.music"] && record.bytes > 3_000_000 && record.skipped.contains { $0.why == .inUse })
        #expect(FileManager.default.fileExists(atPath: record.items.first?.now ?? ""), "it's still there")

        // Also after a restart, and once the app is closed it goes back.
        isOpen.withLock { $0 = false }
        let restarted = mac.cleaner()
        await restarted.recover()
        #expect(await restarted.records.map(\.id) == [record.id])
        #expect(await restarted.putBack(record.id)?.state == .putBack)
        #expect(mac.contents == before && mac.listing(of: "~/Library/Application Support/LowTide/Cleanups").isEmpty)
    }

    @Test func leavesOpenAppsAlone() async throws {
        let mac = try filled(), cleaner = mac.cleaner { $0 == "com.music" }
        let targets = try [mac.target("~/Library/Caches/com.music", app: "com.music"), mac.target("~/Library/Caches/com.chat", app: "com.chat")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        #expect(mac.exists("~/Library/Caches/com.music/b.db") && !mac.exists("~/Library/Caches/com.chat"))
        #expect(record.skipped == [.init(path: "/Users/tester/Library/Caches/com.music", why: .inUse)])
    }

    @Test func putsBackOnlyWhileTheAppIsClosed() async throws {
        let mac = try filled(), before = mac.contents, isOpen = OSAllocatedUnfairLock(initialState: false)
        let cleaner = mac.cleaner { $0 == "com.music" && isOpen.withLock { $0 } }
        let targets = try [mac.target("~/Library/Caches/com.music", app: "com.music"), mac.target("~/Library/Caches/com.chat", app: "com.chat")]
        let record = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        isOpen.withLock { $0 = true }
        let half = try #require(await cleaner.putBack(record.id))
        #expect(half.isWaiting && half.skipped.map(\.why) == [.inUse] && half.items.map(\.app) == ["com.music"])
        #expect(!mac.exists("~/Library/Caches/com.music") && mac.exists("~/Library/Caches/com.chat/images.bin"))
        isOpen.withLock { $0 = false }
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(mac.contents == before && mac.listing(of: "~/.Trash").isEmpty)
    }

    @Test func remembersCleanupsAfterARestart() async throws {
        let mac = try filled(), before = mac.contents
        let targets = try [mac.target("~/Library/Caches/com.music")]
        let record = try #require(await mac.cleaner().clean(title: "Caches", parts: ["App caches 3 MB"], batches: [Batch(targets: targets, approved: caches)], protected: [], keep: true))
        let restarted = mac.cleaner()
        #expect(await restarted.records.first?.title == "Caches")
        #expect(await restarted.putBack(record.id)?.state == .putBack)
        #expect(mac.contents == before)

        // A list that's damaged, or that can't be read just now, is set aside and not written over.
        let list = Ledger(places: mac.places).file, files = FileManager.default
        for isReadable in [true, false] {
            try Data("{ broken".utf8).write(to: list)
            if !isReadable { chmod(list.path, 0) }
            #expect(await mac.cleaner().records.isEmpty && !files.fileExists(atPath: list.path))
            let aside = files.names(in: mac.places.support.path).filter { $0.contains("damaged") }
            #expect(aside.count == 1)
            for name in aside { try files.removeItem(atPath: mac.places.support.path + "/" + name) }
        }
    }

    /// Hundreds of random cleanups. Whatever is asked for, only approved and unprotected things may move.
    @Test func neverMovesAnythingElse() async throws {
        for seed in 0..<40 {
            var random = Seeded(seed: UInt64(seed + 1))
            let mac = try FakeMac()
            let areas = ["~/Library/Caches", "~/Documents", "~/Downloads", "~/Library/Keychains", "~/Library/Application Support/Notes", "/Applications/Tool.app", "/Library/Caches"]
            var paths: [String] = []
            for area in areas {
                for i in 0..<Int.random(in: 1...3, using: &random) {
                    let folder = "\(area)/item \(i)"
                    try mac.file("\(folder)/file.bin", kb: Int.random(in: 1...20, using: &random))
                    paths += [area, folder, folder + "/file.bin"]
                }
            }
            let protected = ["~/Library/Caches/item 1", "~/Downloads/item 0"]
            let asked = paths.shuffled(using: &random).prefix(8)
            let before = Dictionary(uniqueKeysWithValues: mac.contents.map { ($0.components(separatedBy: " ").last!, $0) })
            let record = await mac.cleaner().clean(title: "Random", parts: [], batches: [Batch(targets: asked.compactMap { Target($0, in: mac.places) }, approved: ["~/Library/Caches/*", "~/Downloads/*"])], protected: protected, keep: Bool.random(using: &random))

            let left = Set(mac.contents)
            for gone in before.values where !left.contains(gone) {
                let path = gone.components(separatedBy: " ").dropLast(2).joined(separator: " ")
                let isApproved = path.hasPrefix("Users/tester/Library/Caches/item") || path.hasPrefix("Users/tester/Downloads/item")
                let isProtected = path.hasPrefix("Users/tester/Library/Caches/item 1") || path.hasPrefix("Users/tester/Downloads/item 0")
                #expect(isApproved && !isProtected, "moved \(path)")
            }
            #expect(record.map { $0.skipped.count + $0.itemCount > 0 } ?? true)
        }
    }
}

nonisolated struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
