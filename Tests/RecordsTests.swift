import Foundation
import SQLite3
import Testing

struct BigFilesTests {
    @Test func findsOnlyPeoplesOwnFiles() throws {
        let mac = try FakeMac()
        try mac.file("~/Downloads/Old/trip.mov", kb: 9000, changed: 421)
        try mac.file("~/Documents/archive.zip", kb: 7000, changed: 30, lastUsed: 3)
        try mac.file("~/Documents/Ubuntu.utm/Data/disk.img", kb: 8000, changed: 300)
        try mac.file("~/Sites/video.mp4", kb: 6000)
        try mac.file("~/Pictures/Photos Library.photoslibrary/a.heic", kb: 9000)
        try mac.file("~/Library/Application Support/App/data.bin", kb: 9000)
        try mac.file("~/.hidden/data.bin", kb: 9000)
        try mac.file("~/Applications/Game.app/big.bin", kb: 9000)
        try mac.file("~/Code/app/.git/objects/pack/x.pack", kb: 9000)
        try mac.file("~/Documents/Private/diary.mov", kb: 9000)
        try mac.file("~/Documents/small.mov", kb: 100)
        let files = BigFiles.find(mac.look(), atLeast: 5_000_000, protected: ["~/Documents/Private"])
        #expect(files.map(\.name) == ["trip.mov", "Ubuntu.utm", "archive.zip", "video.mp4"])
        #expect(files[0].daysAgo() == 421 && files[0].folder == "Downloads/Old" && files[0].kind == .video)
        #expect(files[1].kind == .machine)
        #expect(files[2].daysAgo() == 3 && files[2].isOpenedDateKnown)
        #expect(!files[0].isOpenedDateKnown)
        #expect(files.allSatisfy { !$0.sharesSpace && $0.frees == $0.bytes })
    }

    @Test func saysWhenACopySharesTheSpace() throws {
        let mac = try FakeMac()
        try mac.file("~/Movies/trip.mov", kb: 9000)
        #expect(clonefile(mac.places.real("~/Movies/trip.mov"), mac.places.real("~/Downloads/trip.mov"), 0) == 0)
        let files = BigFiles.find(mac.look(), atLeast: 5_000_000)
        #expect(files.count == 2 && files.allSatisfy { $0.sharesSpace && $0.frees == 0 && $0.bytes > 8_900_000 })
    }
}

struct JournalTests {
    func journal(_ mac: FakeMac) -> Journal { Journal(places: mac.places) }
    func day(_ days: Double) -> Date { .now.addingTimeInterval(-days * 86_400) }

    @Test func remembersDiskUsePerDay() throws {
        let mac = try FakeMac(), journal = journal(mac)
        for hour in 0..<240 { journal.note(used: Int64(hour) * 1_000_000, at: day(Double(240 - hour) / 24)) }
        let points = journal.used(since: day(30))
        #expect(points.count == 10 || points.count == 11)
        #expect(points.map(\.bytes) == points.map(\.bytes).sorted())
        #expect(points.last?.bytes == 239_000_000)
    }

    @Test func findsThePaceDespiteCleanupsAndDownloads() throws {
        // 1 GB a day, a 20 GB cleanup on day 15, and a 12 GB download that was thrown away again.
        let points = (0...30).map { step -> UsedPoint in
            var bytes: Int64 = 200_000_000_000 + Int64(step) * 1_000_000_000
            if step >= 15 { bytes -= 20_000_000_000 }
            if step == 9 { bytes += 12_000_000_000 }
            return UsedPoint(date: day(Double(30 - step)), bytes: bytes)
        }
        let cleanups: [(date: Date, bytes: Int64)] = [(day(15.2), 20_000_000_000)]
        let found = Pace(points, freed: cleanups), pace = try #require(found)
        #expect(abs(pace.perDay - 1_000_000_000) < 50_000_000)
        let full = try #require(pace.fullDate(free: 100_000_000_000))
        #expect(abs(full.timeIntervalSinceNow / 86_400 - 100) < 6)
        #expect(Pace(Array(points.prefix(5))) == nil, "four days aren't enough")
    }

    @Test func noticesADiskThatIsNotFillingUp() throws {
        let points = (0...20).map { UsedPoint(date: day(Double(20 - $0)), bytes: 200_000_000_000 - Int64($0) * 100_000_000) }
        let pace = try #require(Pace(points))
        #expect(pace.perDay < 0 && pace.fullDate(free: 1_000_000_000) == nil)
    }

    @Test func comparesAreasWithThePast() throws {
        let mac = try FakeMac(), journal = journal(mac)
        let today = ["photos": Totals(bytes: 80_000_000_000, month: 4_000_000_000), "docker": Totals(bytes: 9_000_000_000, month: 1_000_000_000), "macos": Totals(bytes: 40_000_000_000)]
        let early = Growth.changes(.month, now: today, journal: journal)
        #expect(early.source == .newFiles && early.list.map(\.bytes) == [4_000_000_000, 1_000_000_000])

        journal.note(areas: ["photos": 70_000_000_000, "docker": 12_000_000_000, "downloads": 3_000_000_000, "macos": 20_000_000_000], at: day(31))
        journal.note(areas: ["photos": 1], at: day(5))
        let later = Growth.changes(.month, now: today, journal: journal)
        #expect(later.source == .record(days: 31))
        #expect(later.list.map(\.id) == ["photos", "docker", "downloads"] || later.list.map(\.id) == ["photos", "downloads", "docker"])
        #expect(later.list.map(\.bytes) == [10_000_000_000, -3_000_000_000, -3_000_000_000])
        #expect(Growth.changes(.quarter, now: today, journal: journal).source == .newFiles)
    }

    @Test func remembersMemoryAndStaysSmall() throws {
        let mac = try FakeMac(), journal = journal(mac)
        // 30 days with a reading every 5 minutes, for 5 apps.
        for step in stride(from: 0, to: 30 * 288, by: 1) {
            let date = day(30 - Double(step) / 288)
            journal.note(memory: (0..<5).map { ("com.app\($0)", "App \($0)", Int64(($0 + 1) * 100_000_000)) }, at: date)
        }
        let before = journal.count("memory")
        journal.tidy()
        let after = journal.count("memory")
        #expect(before == 43_200 && after < 9_000, "\(before) to \(after)")
        let week = journal.memory(since: day(7), step: 3600)
        #expect(week.count == 5 && (165...170).contains(week["com.app0"]?.count ?? 0))
        #expect(week["com.app2"]?.allSatisfy { $0.bytes == 300_000_000 } == true)
        #expect(journal.memory(since: day(30), step: 14_400, only: ["com.app1"]).keys.sorted() == ["com.app1"])
        journal.tidy()
        #expect(journal.count("memory") == after)
    }

    @Test func keepsTheOldNumbersWhenAChangeStopsHalfway() throws {
        let mac = try FakeMac(), journal = journal(mac)
        journal.note(areas: ["photos": 7])
        for minute in 0..<600 { journal.note(memory: [("com.app", "App", 500_000_000)], at: day(2 + Double(minute) / 1440)) }
        // From here on every new line is refused, like on a disk that has just become full.
        var database: OpaquePointer?
        #expect(sqlite3_open(mac.places.support.appendingPathComponent("journal.sqlite").path, &database) == SQLITE_OK)
        for table in ["area", "memory"] {
            #expect(sqlite3_exec(database, "CREATE TRIGGER full_\(table) BEFORE INSERT ON \(table) BEGIN SELECT RAISE(FAIL, 'full'); END", nil, nil, nil) == SQLITE_OK)
        }
        sqlite3_close(database)
        journal.note(areas: ["photos": 9])
        journal.tidy()
        #expect(journal.areas(daysAgo: 0)?.sizes == ["photos": 7])
        #expect(journal.count("memory") == 600)
    }

    @Test func waitsWhenTheFileCannotBeOpened() throws {
        let mac = try FakeMac(), file = mac.places.support.appendingPathComponent("journal.sqlite").path
        do { journal(mac).note(used: 5) }
        chmod(file, 0)
        let journal = journal(mac)
        #expect(journal.used(since: day(1)).isEmpty)
        chmod(file, 0o600)
        #expect(journal.used(since: day(1)).map(\.bytes) == [5], "nothing was wrong with it, so it's still the same file")
    }

    @Test func survivesADamagedFile() throws {
        let mac = try FakeMac(), file = mac.places.support.appendingPathComponent("journal.sqlite")
        try mac.make("~/Library/Application Support/LowTide")
        try Data(repeating: 65, count: 5000).write(to: file)
        let journal = journal(mac)
        journal.note(used: 5)
        #expect(journal.used(since: day(1)).count == 1)
        #expect(FileManager.default.fileExists(atPath: file.path + ".damaged"))
    }
}
