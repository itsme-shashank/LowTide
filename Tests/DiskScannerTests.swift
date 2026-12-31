import Foundation
import Testing

struct DiskScannerTests {
    @Test func addsUpEveryFolder() throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/a.bin", kb: 2000)
        try mac.file("~/Documents/Deep/Deeper/b.bin", kb: 500)
        try mac.file("~/Downloads/c.bin", kb: 100)
        let tree = mac.scan()

        let documents = try #require(tree.totals(at: "/Users/tester/Documents"))
        #expect(documents.files == 2)
        #expect(abs(documents.bytes - 2_500_000) < 10_000)
        #expect(tree.totals[0].files == 3)
        #expect(tree.totals[0].bytes == documents.bytes + (tree.totals(at: "/Users/tester/Downloads")?.bytes ?? 0))
    }

    @Test func matchesFind() throws {
        let mac = try FakeMac()
        for i in 0..<300 { try mac.file("~/Documents/Folder \(i % 17)/Sub \(i % 5)/file \(i).txt", kb: 1 + i % 9) }
        let tree = mac.scan()
        let all = FileManager.default.enumerator(atPath: mac.folder.path)!.allObjects.count
        #expect(Int(tree.totals[0].files) + tree.count - 1 == all)
    }

    @Test func readsUnusualNames() throws {
        let mac = try FakeMac()
        let names = ["Ünïcödé 文件", "emoji 🌊", "with\nnewline", "quote\"s", String(repeating: "x", count: 200)]
        for name in names { try mac.file("~/Documents/\(name)/file.bin", kb: 1500) }
        let tree = mac.scan()
        let documents = try #require(tree.folder(at: "/Users/tester/Documents"))
        #expect(tree.folders(in: documents).count == names.count)
        for file in tree.files { #expect(FileManager.default.fileExists(atPath: mac.places.real(tree.path(file)))) }
    }

    @Test func neverFollowsLinks() throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/real.bin", kb: 3000)
        try FileManager.default.createSymbolicLink(atPath: mac.places.real("~/Downloads/link"), withDestinationPath: mac.places.real("~/Documents"))
        try FileManager.default.createSymbolicLink(atPath: mac.places.real("~/Documents/loop"), withDestinationPath: mac.places.real("~"))
        let tree = mac.scan()
        #expect(tree.files.count == 1)
        #expect(tree.totals[0].bytes < 3_100_000)
    }

    @Test func countsLinksAndCopiesOnce() throws {
        let mac = try FakeMac()
        let original = mac.places.real(try mac.file("~/Documents/original.bin", kb: 6000))
        #expect(link(original, mac.places.real("~/Documents/hard link.bin")) == 0)
        #expect(clonefile(original, mac.places.real("~/Downloads/finder copy.bin"), 0) == 0)
        let tree = mac.scan()
        // Three names, but the disk holds the contents once.
        #expect(tree.files.count == 3)
        #expect(tree.files.allSatisfy { $0.sharesSpace })
        #expect(abs(tree.totals[0].bytes - 6_000_000) < 20_000)
        #expect(tree.totals[0].shared == tree.totals[0].bytes)
    }

    @Test func knowsWhatReallyComesBack() throws {
        let mac = try FakeMac()
        let original = mac.places.real(try mac.file("~/Documents/original.bin", kb: 6000)), linked = mac.places.real("~/Documents/hard link.bin"), copied = mac.places.real("~/Downloads/finder copy.bin")
        let alone = mac.places.real(try mac.file("~/Documents/alone.bin", kb: 2000))
        #expect(link(original, linked) == 0 && clonefile(original, copied, 0) == 0)
        func frees(_ paths: String...) -> Double { Double(FreedSpace.measure(paths)) / 1_000_000 }
        #expect(abs(frees(alone) - 2) < 0.02)
        #expect(frees(original) == 0 && frees(copied) == 0 && frees(original, linked) == 0, "something else still uses it")
        #expect(abs(frees(original, linked, copied) - 6) < 0.02, "now nothing does")
        #expect(abs(frees(mac.places.real("~/Documents")) - 2) < 0.02)
        #expect(abs(frees(mac.places.real("~")) - 8) < 0.02)
        #expect(frees(mac.places.real("~/Missing")) == 0)

        // Part of the copy changes, so that part is its own.
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: copied))
        try file.write(contentsOf: Data(repeating: 3, count: 1_000_000))
        try file.synchronize()
        try file.close()
        #expect(abs(frees(copied) - 1) < 0.1)
    }

    @Test func reportsFoldersItCannotOpen() throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/Private/secret.bin", kb: 2000)
        try mac.file("~/Documents/Skipped/data.bin", kb: 2000)
        let locked = mac.places.real("~/Documents/Private")
        chmod(locked, 0)
        defer { chmod(locked, 0o755) }
        let tree = mac.scan(skip: ["~/Documents/Skipped"])
        let refused = try #require(tree.folder(at: "/Users/tester/Documents/Private"))
        let skipped = try #require(tree.folder(at: "/Users/tester/Documents/Skipped"))
        #expect(tree.has(.refused, refused))
        #expect(tree.has(.skipped, skipped))
        #expect(tree.files.isEmpty)
    }

    @Test func knowsWhatWasForgottenAndWhatIsNew() throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/old.bin", kb: 2000, changed: 800)
        try mac.file("~/Documents/old but opened.bin", kb: 2000, changed: 800, lastUsed: 20)
        try mac.file("~/Documents/old but moved here.bin", kb: 2000, changed: 800, added: 10)
        try mac.file("~/Documents/moved here, unopened for years.bin", kb: 2000, changed: 800, added: 10, lastUsed: 700)
        try mac.file("~/Documents/new.bin", kb: 2000)
        let tree = mac.scan()
        let documents = try #require(tree.totals(at: "/Users/tester/Documents"))
        #expect(abs(documents.forgotten - 4_000_000) < 20_000)
        #expect(abs(documents.month - 6_000_000) < 20_000)
        let opened = tree.files.filter { $0.opened > 0 }.map(\.name)
        #expect(opened.contains("old but opened.bin"))
    }

    @Test func canBeSavedAndLoaded() throws {
        let mac = try FakeMac()
        try mac.file("~/Documents/\u{301}accent first.bin", kb: 1500)
        for i in 0..<50 { try mac.file("~/Downloads/Folder \(i)/file.bin", kb: 1100) }
        #expect(clonefile(mac.places.real("~/Downloads/Folder 1/file.bin"), mac.places.real("~/Downloads/copy.bin"), 0) == 0)
        let tree = mac.scan()
        let packed = try #require(tree.packed())
        let loaded = try #require(DiskTree(packed: packed))
        #expect(loaded.totals == tree.totals)
        #expect(loaded.files == tree.files && loaded.totals[0].shared > 1_000_000)
        #expect(loaded.file(at: "/Users/tester/Downloads/copy.bin")?.sharesSpace == true && loaded.file(at: "/Users/tester/Downloads/none.bin") == nil)
        #expect((0..<tree.count).allSatisfy { loaded.path($0) == tree.path($0) })
        #expect(DiskTree(packed: Data("not a scan".utf8)) == nil)
    }

    @Test func canBeStopped() throws {
        let mac = try FakeMac()
        for i in 0..<200 { try mac.file("~/Documents/\(i)/file.txt") }
        let scanner = DiskScanner(start: mac.folder.path, threads: 2)
        scanner.cancel()
        #expect(scanner.run() == nil)
    }

    /// The first time an app opens Documents, macOS asks the person and lets the app wait.
    @Test(arguments: [true, false]) func waitsForAnAnswerFromThePerson(isStopped: Bool) async throws {
        let mac = try FakeMac(), documents = mac.places.real("~/Documents"), answer = DispatchSemaphore(value: 0)
        try mac.file("~/Documents/a.bin", kb: 2000)
        try mac.file("~/Downloads/b.bin", kb: 1500)
        let scanner = DiskScanner(start: mac.folder.path, threads: 3, patience: .milliseconds(100)) { path in
            if path == documents { answer.wait() }
            return DiskScanner.opener(path)
        }
        let scan = Task { await withCheckedContinuation { done in DispatchQueue.global().async { done.resume(returning: scanner.run()) } } }
        for _ in 0..<1000 where !scanner.progress.isHeldUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(scanner.progress.isHeldUp && scanner.progress.bytes < 1_600_000, "everything else goes on")
        if isStopped {
            scanner.cancel()
            #expect(await scan.value == nil, "it stops, even without an answer")
            answer.signal()
        } else {
            answer.signal()
            let tree = try #require(await scan.value)
            #expect(tree.files.map(\.name).sorted() == ["a.bin", "b.bin"] && !scanner.progress.isHeldUp)
        }
    }

    @Test func readsTheRealDiskSpace() throws {
        let space = try #require(DiskSpace.read())
        #expect(space.capacity > 0 && space.free > 0 && space.free < space.capacity)
        #expect(space.available >= space.free)
        #expect(space.dataUsed > 0 && space.dataUsed <= space.occupied)
    }
}
