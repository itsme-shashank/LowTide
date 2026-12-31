import Foundation
import Testing

/// The whole review sheet, with every way of removing something.
struct PlanTests {
    func item(_ id: String, _ removal: Removal, _ bytes: Int64 = 1000, isOn: Bool = true, lock: String? = nil) -> JunkItem {
        JunkItem(id: id, name: id, note: "", bytes: bytes, isOn: isOn, lock: lock, removal: removal)
    }
    func group(_ id: String, _ name: String, _ safety: Safety, _ places: [String], _ items: [JunkItem]) -> JunkGroup {
        JunkGroup(id: id, name: name, symbol: "x", hue: .ocean, what: "", after: "", safety: safety, places: places, items: items)
    }

    @Test func carriesOutEveryKind() async throws {
        let mac = try FakeMac(), cleaner = mac.cleaner(), fake = FakeTools()
        try mac.file("~/Library/Caches/com.music/a", kb: 400)
        try mac.file("~/Library/Caches/com.chat/b", kb: 300)
        try mac.file("~/.Trash/old.zip", kb: 200)
        let drive = "~/Library/Mobile Documents/com~apple~CloudDocs/Videos"
        try mac.file("\(drive)/safe.mov", kb: 500)
        try mac.file("\(drive)/uploading.mov", kb: 500)
        try mac.file("\(drive)/Private/diary.mov", kb: 500)
        try mac.file("~/Movies/elsewhere.mov", kb: 500)
        fake.answers["docker image prune"] = "Deleted Images:\nuntagged: x\n\nTotal reclaimed space: 9.1GB\n"
        nonisolated(unsafe) var evicted: [String] = [], removed: [String] = []
        let helpers = CleanupHelpers(tools: fake.tools, isInCloud: { !$0.path.contains("uploading") }, evict: { evicted.append($0.lastPathComponent) }, removePhotos: { removed = $0 })

        let plan = try CleanupPlan([
            group("caches", "App caches", .comesBack, ["~/Library/Caches/*"], [
                item("music", .trash([mac.target("~/Library/Caches/com.music")])), item("chat", .trash([mac.target("~/Library/Caches/com.chat")]), isOn: false),
            ]),
            group("trash", "Trash", .goneForGood, ["~/.Trash/*"], [item("old", .forGood([mac.target("~/.Trash/old.zip")]))]),
            group("icloud", "iCloud files kept on this Mac", .staysInCloud, ["~/Library/Mobile Documents/com~apple~CloudDocs/**/*"], [
                item("videos", .evict(["\(drive)/safe.mov", "\(drive)/uploading.mov", "\(drive)/Private/diary.mov", "~/Movies/elsewhere.mov"].map { try #require(Target($0, in: mac.places)) })),
            ]),
            group("docker", "Docker", .goneForGood, [], [
                item("images", .command(Command(tool: "/fake/docker", arguments: ["image", "prune", "--all", "--force"])), 9_000_000_000), item("volumes", .trash([]), lock: "Never"),
            ]),
            group("photos", "Similar photos", .canPutBack, [], [item("beach", .photos(["1", "2"]), 4_000_000)]),
        ])
        nonisolated(unsafe) var steps: [Double] = []
        let made = await cleaner.run(plan, keep: true, protected: ["\(drive)/Private"], helpers: helpers) { steps.append($0) }

        #expect(made.map(\.title) == ["App caches", "iCloud files kept on this Mac", "Similar photos", "Trash", "Docker"])
        #expect(made[0].isWaiting && !mac.exists("~/Library/Caches/com.music") && mac.exists("~/Library/Caches/com.chat/b"))
        #expect(evicted == ["safe.mov"] && made[1].skipped.map(\.why) == [.notInCloud, .protectedByYou, .notApproved] && made[1].itemCount == 1)
        #expect(mac.exists("\(drive)/safe.mov"), "LowTide itself never deletes a cloud file")
        #expect(removed == ["1", "2"])
        if case .inPhotos = made[2].state {} else { Issue.record("photos wait in Recently Deleted") }
        #expect(made[3].state == .freed && !mac.exists("~/.Trash/old.zip"))
        #expect(made[4].bytes == 9_100_000_000 && made[4].state == .freed)
        #expect(fake.asked == [["docker", "image", "prune", "--all", "--force"]])
        #expect(steps.last == 1 && steps == steps.sorted())
        #expect(await cleaner.records.count == 5)
    }

    @Test func leavesOutWhatIsGoneForGoodUnlessAgreed() {
        let groups = [group("caches", "App caches", .comesBack, [], [item("a", .trash([]))]), group("trash", "Trash", .goneForGood, [], [item("b", .forGood([]))])]
        #expect(CleanupPlan(groups, includeGoneForGood: false).groups.map(\.id) == ["caches"])
        #expect(CleanupPlan(groups).groups.map(\.id) == ["caches", "trash"])
    }

    @Test func tellsWhenAToolRefuses() async throws {
        let mac = try FakeMac(), cleaner = mac.cleaner()
        let tools = Tools(run: { _, _ in .init(status: 1, output: "Error: Cannot connect to the Docker daemon.\n") }, find: { _ in nil })
        let plan = CleanupPlan([group("docker", "Docker", .goneForGood, [], [item("images", .command(Command(tool: "/fake/docker", arguments: [])))])])
        let made = await cleaner.run(plan, keep: false, protected: [], helpers: CleanupHelpers(tools: tools))
        #expect(made[0].bytes == 0 && made[0].skipped.map(\.why) == [.failed("Error: Cannot connect to the Docker daemon.")])
        #expect(await cleaner.records.isEmpty, "nothing happened, so there's nothing to remember")
    }

    @Test func cloudRuleOnlyOpensTheCloudFolder() throws {
        let mac = try FakeMac(), guardian = SafetyGuard(places: mac.places)
        try mac.file("~/Library/Mobile Documents/com~apple~CloudDocs/a.mov")
        try mac.file("~/Library/Keychains/login.keychain-db")
        let cloud = try #require(Target("~/Library/Mobile Documents/com~apple~CloudDocs/a.mov", in: mac.places)), keys = try #require(Target("~/Library/Keychains/login.keychain-db", in: mac.places))
        #expect(throws: Refusal.neverTouched) { try guardian.check(cloud, approved: ["~/**/*"]) }
        #expect(throws: Never.self) { try guardian.check(cloud, approved: ["~/**/*"], staysInCloud: true) }
        #expect(throws: Refusal.neverTouched) { try guardian.check(keys, approved: ["~/**/*"], staysInCloud: true) }
    }

    @Test func namesACleanup() {
        func named(_ names: String...) -> String { CleanupPlan.title(names.map { group($0, $0, .comesBack, [], []) }) }
        #expect(named("App caches") == "App caches")
        #expect(named("App caches", "Xcode build files") == "App caches and Xcode build files")
        #expect(named("App caches", "Old installers", "Trash", "Docker") == "App caches, old installers and 2 more")
    }

    @Test func photosLeaveHistoryAfterAMonth() async throws {
        let mac = try FakeMac(), cleaner = mac.cleaner()
        let plan = CleanupPlan([group("photos", "Similar photos", .canPutBack, [], [item("beach", .photos(["1"]))])])
        let helpers = CleanupHelpers(removePhotos: { _ in })
        _ = await cleaner.run(plan, keep: true, protected: [], helpers: helpers)
        #expect(await cleaner.tidy(now: .now.addingTimeInterval(29 * 86_400))[0].state != .freed)
        #expect(await cleaner.tidy(now: .now.addingTimeInterval(31 * 86_400))[0].state == .freed)
    }

    @Test func explainsWhenOnlyFinderMayMoveAnApp() async throws {
        struct Refusing: TrashCan { func put(_ item: URL) throws -> URL { throw CocoaError(.fileWriteNoPermission) } }
        let mac = try FakeMac()
        try mac.app("Notes Plus", "com.example.notes", isFromStore: true)
        try mac.file("~/Library/Application Support/com.example.notes/data.db", kb: 40)
        let app = try #require(AppFiles.all(mac.look()).first), cleaner = Cleaner(places: mac.places, trashCan: Refusing())
        let record = try #require(await cleaner.uninstall(app, protected: []))
        #expect(record.skipped.map(\.why) == [.needsFinder] && record.items.isEmpty)
        #expect(mac.exists("~/Library/Application Support/com.example.notes/data.db"), "its data stays when the app does")
    }

    @Test func asksFinderForAppsThatBelongToMacOS() async throws {
        let mac = try FakeMac()
        try mac.app("Notes Plus", "com.example.notes", isFromStore: true)
        try mac.file("~/Library/Application Support/com.example.notes/data.db", kb: 40)
        try mac.make("~/.Trash")
        let real = mac.places.real("/Applications/Notes Plus.app"), trashed = mac.places.real("~/.Trash/Notes Plus.app")
        nonisolated final class Person: @unchecked Sendable { var saysNo = true }
        nonisolated(unsafe) var asked: [Command] = []
        let person = Person()
        let finder = Tools(run: { command, _ in
            asked.append(command)
            if person.saysNo { return .init(status: 1, output: "execution error: User canceled. (-128)\n") }
            try? FileManager.default.moveItem(atPath: real, toPath: trashed)
            return .init(status: 0, output: trashed + "/\n")
        }, find: { _ in nil })
        // Only stands in for the app: everything else may use the pretend Trash.
        let trash = SystemTrash(tools: finder, move: { item in
            if item.pathExtension == "app" { throw CocoaError(.fileWriteNoPermission) }
            return try FakeTrash(places: mac.places).put(item)
        })
        let app = try #require(AppFiles.all(mac.look()).first), cleaner = Cleaner(places: mac.places, trashCan: trash)

        let refused = try #require(await cleaner.uninstall(app, protected: []))
        #expect(refused.skipped.map(\.why) == [.failed("You cancelled it.")] && mac.exists("/Applications/Notes Plus.app"))
        #expect(mac.exists("~/Library/Application Support/com.example.notes/data.db"))

        person.saysNo = false
        let record = try #require(await cleaner.uninstall(app, protected: []))
        #expect(asked.last?.tool == "/usr/bin/osascript" && asked.last?.arguments.last == real, "the path isn't part of the script")
        #expect(asked.last?.arguments.dropLast().contains { $0.contains(real) } == false)
        #expect(record.isWaiting && record.items.first?.now == trashed && !mac.exists("/Applications/Notes Plus.app"))
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(mac.exists("/Applications/Notes Plus.app") && mac.exists("~/Library/Application Support/com.example.notes/data.db"))

        try trash.takeOut(URL(fileURLWithPath: trashed), to: URL(fileURLWithPath: real))
        #expect(asked.last?.arguments.suffix(2) == [trashed, mac.places.real("/Applications")])
        #expect(throws: CocoaError.self, "Finder can't rename while it moves") { try trash.takeOut(URL(fileURLWithPath: trashed), to: URL(fileURLWithPath: real + "x.app")) }
    }
}
