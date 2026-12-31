import Foundation
import Testing

struct AppFilesTests {
    func filled() throws -> FakeMac {
        let mac = try FakeMac()
        try mac.app("Slack", "com.tinyspeck.slackmacgap", isFromStore: true)
        try mac.app("Notes Pro", "com.maker.notes")
        try mac.app("Notes Pro Viewer", "com.maker.notesviewer")
        try mac.file("~/Library/Application Support/Slack/data.db", kb: 700)
        try mac.file("~/Library/Application Support/Slack/Code Cache/js/x", kb: 300)
        try mac.file("~/Library/Caches/com.tinyspeck.slackmacgap/y", kb: 200)
        try mac.file("~/Library/Preferences/com.tinyspeck.slackmacgap.plist", kb: 4)
        try mac.file("~/Library/Containers/com.maker.notes/Data/doc.txt", kb: 90)
        try mac.file("~/Library/Group Containers/ABCDE12345.com.maker.notes/shared.db", kb: 60)
        try mac.file("~/Library/Group Containers/ABCDE12345.com.maker.shared/everyone.db", kb: 60)
        try mac.file("~/Library/Preferences/com.maker.notesviewer.plist", kb: 8)
        try mac.file("~/Library/Application Support/Unrelated/x", kb: 500)
        try mac.file("~/Documents/Slack/export.zip", kb: 500)
        return mac
    }

    @Test func findsExactlyWhatBelongsToAnApp() throws {
        let mac = try filled(), apps = Dictionary(uniqueKeysWithValues: AppFiles.all(mac.look()).map { ($0.name, $0) })
        let slack = try #require(apps["Slack"])
        #expect(slack.bundle.source == .appStore && slack.data.count == 2 && slack.caches.count == 1 && slack.innerCaches.count == 1)
        #expect(abs(slack.dataBytes - 704_000) < 12_000 && abs(slack.cacheBytes - 500_000) < 12_000)
        #expect(slack.bytes == slack.appBytes + slack.dataBytes + slack.cacheBytes)
        let notes = try #require(apps["Notes Pro"])
        #expect(Set(notes.data.map(\.path.lastPathName)) == ["com.maker.notes", "ABCDE12345.com.maker.notes"])
        #expect(apps["Notes Pro Viewer"]?.data.map(\.path.lastPathName) == ["com.maker.notesviewer.plist"])
        #expect(AppFiles.all(mac.look(hasFullAccess: false)).first { $0.name == "Notes Pro" }?.data.isEmpty == true)
    }

    @Test func usesTheNameFinderShows() throws {
        let mac = try FakeMac()
        try mac.app("Sketchbook_7_Store", "com.maker.sketchbook", extra: ["CFBundleDevelopmentRegion": "en", "LSHasLocalizedDisplayName": true])
        try mac.file("/Applications/Sketchbook_7_Store.app/Contents/Resources/en.lproj/InfoPlist.strings", text: "CFBundleDisplayName = \"Sketchbook\";")
        try mac.file("~/Library/Application Support/Sketchbook_7_Store/x.db", kb: 50)
        // Asking Finder makes macOS remember the app, so it has to forget it again.
        defer { _ = Tools().run(Command(tool: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", arguments: ["-u", mac.places.real("/Applications/Sketchbook_7_Store.app")]), 10) }
        let look = mac.look(names: AppCatalog.finderName), app = try #require(look.apps.apps.first)
        #expect(app.name == "Sketchbook" && app.fileName == "Sketchbook_7_Store")
        #expect(look.apps.app(forInstaller: "Sketchbook-7.2.dmg")?.id == app.id, "installers use either name")
        #expect(AppFiles.all(look)[0].data.map(\.path.lastPathName) == ["Sketchbook_7_Store"], "folders too")
    }

    @Test func uninstallsAndPutsEverythingBack() async throws {
        let mac = try filled(), before = mac.contents + mac.listing(of: "~/Library/Application Support/Slack"), cleaner = mac.cleaner()
        let slack = try #require(AppFiles.all(mac.look()).first { $0.name == "Slack" })
        let record = try #require(await cleaner.uninstall(slack, protected: []))
        #expect(!mac.exists("/Applications/Slack.app") && !mac.exists("~/Library/Application Support/Slack") && !mac.exists("~/Library/Preferences/com.tinyspeck.slackmacgap.plist"))
        #expect(mac.exists("~/.Trash/Slack.app") && mac.exists("~/Documents/Slack/export.zip") && mac.exists("/Applications/Notes Pro.app"))
        #expect(record.skipped.isEmpty && record.parts.count == 3 && record.bytes == slack.bytes)
        #expect(await cleaner.records.count == 1)
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(mac.contents + mac.listing(of: "~/Library/Application Support/Slack") == before)
        #expect(mac.listing(of: "~/.Trash").isEmpty)
    }

    @Test func uninstallsButKeepsTheData() async throws {
        let mac = try filled(), before = mac.contents + mac.listing(of: "~/Library/Application Support/Slack"), cleaner = mac.cleaner()
        let slack = try #require(AppFiles.all(mac.look()).first { $0.name == "Slack" })
        #expect(!slack.innerCaches.isEmpty && !slack.caches.isEmpty)
        let record = try #require(await cleaner.uninstall(slack, keepsData: true, protected: []))
        #expect(!mac.exists("/Applications/Slack.app") && mac.exists("~/Library/Application Support/Slack/data.db") && mac.exists("~/Library/Preferences/com.tinyspeck.slackmacgap.plist"))
        #expect((slack.caches + slack.innerCaches).allSatisfy { !mac.exists($0.path) })
        #expect(record.skipped.isEmpty && record.bytes == slack.appBytes + slack.cacheBytes && record.parts.contains("its data stays"))
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        #expect(mac.contents + mac.listing(of: "~/Library/Application Support/Slack") == before)
    }

    @Test func freesAnUninstalledApp() async throws {
        let mac = try filled(), cleaner = mac.cleaner()
        try mac.file("~/.Trash/mine.txt")
        let record = try #require(await cleaner.uninstall(AppFiles.all(mac.look()).first { $0.name == "Slack" }!, protected: []))
        #expect(await cleaner.freeNow(record.id)?.state == .freed)
        #expect(mac.listing(of: "~/.Trash").count == 1)
    }

    @Test func doesNothingWhenTheAppCannotMove() async throws {
        let mac = try filled(), before = mac.contents
        let slack = try #require(AppFiles.all(mac.look()).first { $0.name == "Slack" })
        // Someone pressed Cancel when macOS asked for a password.
        nonisolated struct Refuses: TrashCan { func put(_ item: URL) throws -> URL { throw CocoaError(.userCancelled) } }
        let record = await Cleaner(places: mac.places, trashCan: Refuses()).uninstall(slack, protected: [])
        #expect(record?.items.isEmpty == true && record?.skipped.count == 1)
        #expect(mac.contents == before && mac.exists("~/Library/Application Support/Slack/data.db"))
        // Or the app is still open.
        #expect(await mac.cleaner { $0 == slack.id }.uninstall(slack, protected: [])?.skipped.first?.why == .inUse)
        #expect(mac.contents == before)
    }

    @Test func movesReadOnlyFolders() async throws {
        let mac = try FakeMac(), cleaner = mac.cleaner()
        try mac.file("~/Library/Caches/com.locked.one/a.bin", kb: 30)
        chmod(mac.places.real("~/Library/Caches/com.locked.one"), 0o555)
        let record = try #require(await cleaner.clean(title: "x", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.locked.one")], approved: ["~/Library/Caches/*"])], protected: [], keep: true))
        #expect(record.skipped.isEmpty && !mac.exists("~/Library/Caches/com.locked.one"))
        #expect(await cleaner.putBack(record.id)?.state == .putBack)
        var info = stat()
        #expect(stat(mac.places.real("~/Library/Caches/com.locked.one"), &info) == 0 && info.st_mode & 0o777 == 0o555)
        chmod(mac.places.real("~/Library/Caches/com.locked.one"), 0o755)
    }
}

struct StartupTests {
    func filled() throws -> (FakeMac, FakeTools) {
        let mac = try FakeMac(), fake = FakeTools()
        try mac.app("Google Chrome", "com.google.Chrome")
        try mac.app("Music Box", "com.maker.music")
        func agent(_ folder: String, _ label: String, _ extra: [String: Any]) throws {
            try mac.make(folder)
            try PropertyListSerialization.data(fromPropertyList: ["Label": label].merging(extra) { $1 }, format: .xml, options: 0).write(to: mac.places.url("\(folder)/\(label).plist"))
        }
        try agent("~/Library/LaunchAgents", "com.google.keystone.agent", ["RunAtLoad": true, "StartInterval": 3600, "ProgramArguments": ["/x/ksadmin"]])
        try agent("~/Library/LaunchAgents", "com.maker.music.helper", ["KeepAlive": true, "Program": "/Applications/Music Box.app/Contents/Helper"])
        try agent("/Library/LaunchAgents", "org.tool.sync", ["StartCalendarInterval": ["Hour": 3]])
        try agent("~/Library/LaunchAgents", "com.never.runs", [:])
        try agent("~/Library/LaunchAgents", "com.apple.thing", ["RunAtLoad": true])
        fake.answers["launchctl print-disabled gui/501"] = """
        \tdisabled services = {
        \t\t"org.tool.sync" => disabled
        \t\t"ABCDE12345.com.maker.music.login" => enabled
        \t\t"com.apple.Siri.agent" => enabled
        \t}
        """
        fake.answers["launchctl list"] = "PID\tStatus\tLabel\n812\t0\tcom.maker.music.helper\n-\t0\tcom.google.keystone.agent\n"
        fake.answers["launchctl"] = ""
        return (mac, fake)
    }

    @Test func listsWhatStartsByItself() throws {
        let (mac, fake) = try filled()
        let items = StartupItems.read(mac.look(tools: fake.tools), user: 501) { $0 == 812 ? 90_000_000 : 0 }
        #expect(items.map(\.id) == ["com.maker.music.helper", "com.google.keystone.agent", "ABCDE12345.com.maker.music.login", "org.tool.sync"])
        #expect(items.map(\.name) == ["Music Box", "Google Chrome", "Music Box", "Sync"])
        #expect(items.map(\.isOn) == [true, true, true, false])
        #expect(items[0].memory == 90_000_000 && items[0].kind == "Starts when you log in and keeps running")
        #expect(items[1].kind == "Update checker, runs in the background" && items[2].file == nil)
        #expect(items[2].kind == "Login helper, runs in the background")
        #expect(!fake.asked.contains { $0.contains("disable") || $0.contains("bootout") })
    }

    @Test func switchesItemsWithoutDeletingThem() throws {
        let (mac, fake) = try filled(), look = mac.look(tools: fake.tools), items = StartupItems.read(look, user: 501), before = mac.contents
        let helper = try #require(items.first { $0.id == "com.maker.music.helper" }), sync = try #require(items.first { $0.id == "org.tool.sync" })
        let login = try #require(items.first { $0.file == nil })
        #expect(StartupItems.set(helper, on: false, look, user: 501))
        #expect(StartupItems.set(sync, on: true, look, user: 501))
        #expect(fake.asked.suffix(4) == [
            ["launchctl", "disable", "gui/501/com.maker.music.helper"], ["launchctl", "bootout", "gui/501/com.maker.music.helper"],
            ["launchctl", "enable", "gui/501/org.tool.sync"], ["launchctl", "bootstrap", "gui/501", mac.places.real("/Library/LaunchAgents/org.tool.sync.plist")],
        ])
        #expect(!StartupItems.set(login, on: false, look, user: 501), "only System Settings may change this one")
        #expect(mac.contents == before)
    }
}

struct UpdatesTests {
    @Test(arguments: [
        ("144.0", "143.0", true), ("1.2.84", "1.2.81", true), ("4.57", "4.57", false), ("4.57.0", "4.57", false), ("2.1", "2.1.3", false), ("2.1.3", "2.1", true),
        ("10.0", "9.9", true), ("1.10", "1.9", true), ("2.1.0.4821", "2.1", false), ("126.1.0-beta", "126.1", false), ("", "1.0", false), ("abc", "1.0", false), ("v2.0", "1.9", true),
    ])
    func comparesVersions(new: String, old: String, expected: Bool) { #expect(UpdateFinder.isNewer(new, than: old) == expected) }

    let store = AppBundle(id: "com.store.app", name: "Store App", path: "/Applications/Store App.app", version: "4.0", source: .appStore)
    let own = AppBundle(id: "com.own.app", name: "Own", path: "/Applications/Own.app", version: "1.0", feed: URL(string: "https://own.example/appcast.xml"))
    let brew = AppBundle(id: "com.brew.app", name: "Brewed", path: "/Applications/Brewed.app", version: "2.0", source: .homebrew)
    let site = AppBundle(id: "com.site.app", name: "Site App", path: "/Applications/Site App.app", version: "3.0")
    let twin = AppBundle(id: "org.other.siteapp", name: "Site App", path: "/Applications/Two/Site App.app", version: "1.0")

    let appcast = """
    <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
    <item><sparkle:version>300</sparkle:version><sparkle:shortVersionString>3.0</sparkle:shortVersionString><sparkle:channel>beta</sparkle:channel><enclosure url="x"/></item>
    <item><title>2.0</title><enclosure url="x" sparkle:version="200" sparkle:shortVersionString="2.0"/></item>
    <item><title>9.0</title><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure url="x" sparkle:shortVersionString="9.0"/></item>
    <item><title>1.5</title><enclosure url="x" sparkle:version="150" sparkle:shortVersionString="1.5"/></item>
    </channel></rss>
    """
    let casks = """
    [{"token":"brewed","version":"2.1,8812","homepage":"https://brewed.example","artifacts":[{"app":["Brewed.app"]},{"zap":[{"trash":["~/Library/Preferences/com.brew.app.plist"]}]}]},
     {"token":"b@beta","version":"9.9","homepage":"https://brewed.example","artifacts":[{"app":["Brewed.app"]},{"zap":[{"trash":["com.brew.app"]}]}]},
     {"token":"site","version":"3.2","homepage":"https://site.example","artifacts":[{"app":["Site App.app",{"target":"x"}]},{"uninstall":[{"quit":"com.site.app"}]}]}]
    """

    @Test func findsUpdatesInAllPlaces() async {
        let asked = Asked(), lookup = #"{"results":[{"bundleId":"com.store.app","version":"4.1","trackId":77}]}"#
        let finder = UpdateFinder(fetch: { [appcast, casks] url in
            asked.add(url)
            return Data((url.host == "itunes.apple.com" ? lookup : url.host == "own.example" ? appcast : casks).utf8)
        }, country: "US")
        let (updates, failures) = await finder.find([store, own, brew, site, twin])
        #expect(failures == 0)
        #expect(updates == [
            AppUpdate(appID: "com.brew.app", version: "2.1", way: .homebrew("brewed")), AppUpdate(appID: "com.own.app", version: "2.0", way: .inApp),
            AppUpdate(appID: "com.site.app", version: "3.2", way: .website(URL(string: "https://site.example")!)),
            AppUpdate(appID: "com.store.app", version: "4.1", way: .appStore(URL(string: "macappstore://apps.apple.com/app/id77")!)),
        ])
        // Apps from elsewhere are compared here, so their names never leave this Mac.
        #expect(!asked.all.contains { $0.absoluteString.contains("com.site.app") || $0.absoluteString.contains("com.brew.app") || $0.absoluteString.contains("Site") })
        #expect(asked.all.count == 3)
    }

    @Test func reportsWhenThereIsNoConnection() async {
        let finder = UpdateFinder(fetch: { _ in throw URLError(.notConnectedToInternet) })
        let (updates, failures) = await finder.find([store, own, brew])
        #expect(updates.isEmpty && failures == 2)
    }

    @Test func survivesNonsense() async {
        let finder = UpdateFinder(fetch: { _ in Data("<html>Sign in to the hotel network</html>".utf8) })
        #expect(await finder.find([store, own, brew, site]).updates.isEmpty)
    }

    nonisolated final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        var all: [URL] { lock.withLock { urls } }
        func add(_ url: URL) { lock.withLock { urls.append(url) } }
    }
}
