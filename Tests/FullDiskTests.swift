import Foundation
import Testing

/// A real but tiny disk, made from an image file. Finder doesn't show it, and it's gone after the test.
nonisolated final class SmallDisk: Sendable {
    let mac: FakeMac
    private let folder = FakeMac.newFolder

    /// Takes a second or two, so other tests don't wait for it.
    @concurrent static func make() async throws -> SmallDisk {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global().async { done.resume(with: Result { try SmallDisk() }) }
        }
    }

    private init() throws {
        let disk = folder.appendingPathComponent("disk"), image = folder.appendingPathComponent("small.dmg").path
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        try Self.hdiutil("create", "-quiet", "-size", "70m", "-fs", "APFS", "-volname", "LowTide test", image)
        try Self.hdiutil("attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", disk.path, image)
        mac = try FakeMac(in: disk)
    }

    deinit {
        try? Self.hdiutil("detach", "-quiet", "-force", folder.appendingPathComponent("disk").path)
        try? FileManager.default.removeItem(at: folder)
    }

    private static func hdiutil(_ arguments: String...) throws {
        let answer = Tools().run(Command(tool: "/usr/bin/hdiutil", arguments: arguments), 25)
        if answer?.isFine != true { throw CocoaError(.fileWriteUnknown) }
    }

    var space: DiskSpace? { DiskSpace.read(volume: mac.folder.path) }

    /// Writes until macOS says there's no room for a single byte more.
    func fill() {
        try? mac.make("~/Documents/Filler")
        var number = 0
        for size in [1 << 23, 1 << 20, 1 << 16, 1 << 12, 1] {
            let part = [UInt8](repeating: 5, count: size)
            while true {
                number += 1
                let fd = open(mac.places.real("~/Documents/Filler/\(number)"), O_CREAT | O_WRONLY, 0o644)
                if fd < 0 { break }
                let isWritten = write(fd, part, size) == size
                close(fd)
                if !isWritten { break }
            }
            sync_volume_np(mac.folder.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)
        }
    }

    func makeRoom() { try? FileManager.default.removeItem(atPath: mac.places.real("~/Documents/Filler")) }
}

/// People open a cleaning app when their disk is full, so it has to work then.
/// One disk at a time, because macOS can get stuck when it makes many at once.
@Suite(.serialized, .timeLimit(.minutes(1)))
struct FullDiskTests {
    private let caches = ["~/Library/Caches/*"]

    private func filled() async throws -> (SmallDisk, FakeMac, [Target]) {
        let disk = try await SmallDisk.make(), mac = disk.mac
        try mac.file("~/Library/Caches/com.music/song.bin", kb: 15_000)
        try mac.file("~/Library/Caches/com.chat/images.bin", kb: 4000)
        try mac.make("~/.Trash")
        return (disk, mac, try [mac.target("~/Library/Caches/com.music"), mac.target("~/Library/Caches/com.chat")])
    }

    @Test func freesSpaceWhenNothingFitsAnyMore() async throws {
        let (disk, mac, targets) = try await filled(), cleaner = mac.cleaner { $0 == "com.chat" }
        disk.fill()
        let before = try #require(disk.space)
        #expect(before.isFull && (try? Data(count: 200_000).write(to: mac.places.url("~/one more"))) == nil, "it's really full")

        // Keeping things needs a little room for the list of what goes where.
        let batch = Batch(targets: targets, approved: caches)
        let kept = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [batch], protected: [], keep: true))
        #expect(kept.skipped.map(\.why) == [.diskFull, .diskFull] && kept.bytes == 0 && kept.state == .freed)
        #expect(mac.exists("~/Library/Caches/com.music/song.bin") && mac.listing(of: "~/.Trash").isEmpty)

        // Freeing it right away doesn't, and follows the same rules.
        var open = targets[1]
        open.app = "com.chat"
        let documents = try #require(Target("~/Documents/Filler", in: mac.places))
        let freed = try #require(await cleaner.clean(title: "Caches", parts: [], batches: [Batch(targets: [targets[0], open, documents], approved: caches)], protected: [], keep: false))
        #expect(freed.state == .freed && freed.freed != nil && abs(freed.bytes - 15_000_000) < 50_000 && freed.items.isEmpty)
        #expect(freed.skipped.map(\.why) == [.inUse, .notApproved])
        #expect(!mac.exists("~/Library/Caches/com.music") && mac.exists("~/Library/Caches/com.chat/images.bin") && mac.exists("~/Documents/Filler/1"))
        #expect((disk.space?.free ?? 0) > before.free + 14_000_000)
        #expect(await mac.cleaner().records.map(\.bytes) == [freed.bytes], "it's in History after a restart")
        #expect(mac.listing(of: "~/Library/Application Support/LowTide/Cleanups").isEmpty)
    }

    @Test func keepsItsHistoryOnAFullDisk() async throws {
        let (disk, mac, _) = try await filled(), file = mac.places.support.appendingPathComponent("journal.sqlite").path
        do {
            let journal = Journal(places: mac.places)
            for day in 1...20 { journal.note(used: Int64(day), at: .now.addingTimeInterval(Double(-day) * 86_400)) }
            for minute in 0..<4000 { journal.note(memory: [("com.app", "App", 500_000_000)], at: .now.addingTimeInterval(Double(-minute) * 60 - 90_000)) }
        }
        disk.fill()
        let journal = Journal(places: mac.places)
        journal.note(used: 5)
        journal.tidy()
        #expect(!FileManager.default.fileExists(atPath: file + ".damaged"))

        disk.makeRoom()
        #expect(journal.used(since: .now.addingTimeInterval(-30 * 86_400)).count >= 20)
        #expect(journal.memory(since: .now.addingTimeInterval(-7 * 86_400), step: 3600)["com.app"]?.count ?? 0 > 60, "nothing got lost")
        journal.note(used: 6)
        #expect(journal.used(since: .now.addingTimeInterval(-3600)).map(\.bytes) == [6])
    }

    @Test func startsItsHistoryOnceThereIsRoom() async throws {
        let (disk, mac, _) = try await filled()
        disk.fill()
        let journal = Journal(places: mac.places)
        journal.note(used: 1)
        #expect(journal.used(since: .now.addingTimeInterval(-3600)).isEmpty)
        #expect(!mac.exists("~/Library/Application Support/LowTide/journal.sqlite.damaged"), "a full disk doesn't mean the file is broken")
        #expect(ProtectedFolders(places: mac.places).save(["~/Movies"]) == false, "and it says so when it can't save")
        disk.makeRoom()
        journal.note(used: 2)
        #expect(journal.used(since: .now.addingTimeInterval(-3600)).map(\.bytes) == [2])
        #expect(ProtectedFolders(places: mac.places).save(["~/Movies"]) && ProtectedFolders(places: mac.places).load() == ["~/Movies"])
    }
}
