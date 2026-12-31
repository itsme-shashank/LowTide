import Foundation
import Testing

nonisolated extension FakeMac {
    /// Puts a small pretend app in the Applications folder.
    func app(_ name: String, _ id: String, version: String = "1.0", in folder: String = "/Applications", extra: [String: Any] = [:], isFromStore: Bool = false) throws {
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": version, "CFBundleExecutable": name].merging(extra) { $1 }
        try make("\(folder)/\(name).app/Contents")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: places.url("\(folder)/\(name).app/Contents/Info.plist"))
        try file("\(folder)/\(name).app/Contents/MacOS/\(name)", kb: 40)
        if isFromStore { try file("\(folder)/\(name).app/Contents/_MASReceipt/receipt", kb: 1) }
    }

    /// The name of an app's file. Asking Finder would make macOS remember every pretend app.
    static func plainName(_ path: String) -> String { (path.lastPathName as NSString).deletingPathExtension }

    func look(hasFullAccess: Bool = true, open: Set<String> = [], registered: Set<String> = [], names: (String) -> String = plainName, tools: Tools = Tools(run: { _, _ in nil }, find: { _ in nil })) -> Mac {
        Mac(places: places, tree: scan(), apps: AppCatalog.read(places, lastOpened: { _ in nil }, shownName: names), hasFullAccess: hasFullAccess, isOpen: { open.contains($0) }, isRegistered: { registered.contains($0) }, tools: tools)
    }
}

/// Every group must only offer things its own rules allow, or cleaning them would fail.
nonisolated func expectAllowed(_ group: JunkGroup, _ mac: FakeMac, sourceLocation: SourceLocation = #_sourceLocation) {
    let guardian = SafetyGuard(places: mac.places)
    for item in group.items {
        for target in item.removal.targets {
            #expect(throws: Never.self, "\(target.path)", sourceLocation: sourceLocation) { try guardian.check(target, approved: group.places) }
        }
    }
}

struct EverydayTests {
    @Test func findsAppCaches() throws {
        let mac = try FakeMac()
        try mac.app("Spotify", "com.spotify.client")
        try mac.app("Google Chrome", "com.google.Chrome")
        try mac.app("Slack", "com.tinyspeck.slackmacgap")
        try mac.file("~/Library/Caches/com.spotify.client/Data/a.file", kb: 60_000)
        try mac.file("~/Library/Caches/Google/Chrome/Default/Cache/data_1", kb: 50_000)
        try mac.file("~/Library/Caches/Google/AndroidStudio2026.1/index", kb: 50_000)
        try mac.file("~/Library/Application Support/Slack/Code Cache/js/1", kb: 30_000)
        try mac.file("~/Library/Application Support/Slack/Cache/Cache_Data/2", kb: 10_000)
        try mac.file("~/Library/Application Support/Slack/storage/root-state.json", kb: 90)
        try mac.file("~/Library/Caches/com.small.one/x", kb: 100)
        try mac.file("~/Library/Caches/com.small.two/x", kb: 100)
        try mac.file("~/Library/Caches/com.apple.Safari/x", kb: 40_000)
        try mac.file("~/Library/Caches/Homebrew/x", kb: 40_000)
        try mac.file("~/Library/Caches/Mystery Folder/x", kb: 40_000)

        let group = Everyday.caches(mac.look())
        #expect(group.items.map(\.name) == ["Spotify", "Google Chrome", "Slack", "2 other apps"])
        #expect(group.items.allSatisfy { $0.isOn })
        #expect(group.items[0].note == "Recently played music")
        let paths = group.items.flatMap { $0.removal.targets }.map(\.path)
        #expect(!paths.contains { $0.contains("AndroidStudio") || $0.contains("storage") || $0.contains("com.apple") || $0.contains("Homebrew") || $0.contains("Mystery") })
        #expect(paths.contains("/Users/tester/Library/Application Support/Slack/Code Cache/js"))
        expectAllowed(group, mac)

        let whileOpen = Everyday.caches(mac.look(open: ["com.spotify.client"]))
        #expect(whileOpen.items[0].isLocked && !whileOpen.items[0].isOn)
    }

    @Test func findsInstallers() throws {
        let mac = try FakeMac()
        try mac.app("Figma", "com.figma.Desktop", version: "126.1")
        try mac.app("Visual Studio Code", "com.microsoft.VSCode")
        try mac.app("Xcode", "com.apple.dt.Xcode", version: "27.3")
        try mac.app("Docker", "com.docker.docker")
        try mac.file("~/Downloads/Figma-arm64.dmg", kb: 5000, changed: 60)
        try mac.file("~/Downloads/VSCode-darwin-universal.dmg", kb: 4000, changed: 60)
        try mac.file("~/Downloads/Xcode_26.4.xip", kb: 9000, changed: 60)
        try mac.file("~/Desktop/Docker.dmg", kb: 3000, changed: 1)
        try mac.file("~/Downloads/Old/ubuntu-24.04-arm64.iso", kb: 8000, changed: 300)
        try mac.file("~/Downloads/holiday.zip", kb: 7000)
        try mac.file("~/Documents/Tool.dmg", kb: 7000)
        try mac.file("~/Downloads/Dockerfile notes.pkg", kb: 2000, changed: 60)

        let group = Everyday.installers(mac.look()), byName = Dictionary(uniqueKeysWithValues: group.items.map { ($0.name, $0) })
        #expect(group.items.count == 6)
        #expect(byName["Figma-arm64.dmg"]?.isOn == true && byName["Figma-arm64.dmg"]?.note == "Figma 126.1 is installed")
        #expect(byName["VSCode-darwin-universal.dmg"]?.isOn == true)
        #expect(byName["Xcode_26.4.xip"]?.isOn == true)
        #expect(byName["Docker.dmg"]?.isOn == false, "a brand new download may not be installed yet")
        #expect(byName["ubuntu-24.04-arm64.iso"]?.isOn == false && byName["ubuntu-24.04-arm64.iso"]?.note == "Downloaded 10 months ago")
        #expect(byName["Dockerfile notes.pkg"]?.isOn == false)
        expectAllowed(group, mac)
    }

    @Test func findsLeftoversWithoutGuessing() throws {
        let mac = try FakeMac()
        try mac.app("Chrome", "com.google.Chrome")
        try mac.file("/Library/LaunchDaemons/com.vpn.helper.plist", changed: 400)
        // A deleted app: a settings file and data under the same ID.
        try mac.file("~/Library/Preferences/com.sketchy.sketch3.plist", kb: 8, changed: 300)
        try mac.file("~/Library/Application Support/com.sketchy.sketch3/big.bin", kb: 9000, changed: 300)
        try mac.file("~/Library/Application Scripts/ABCDE12345.group.com.sketchy.sketch3/run.scpt", kb: 4, changed: 300)
        // Removed lately: offered, but not ticked.
        try mac.file("~/Library/Preferences/com.recent.app.plist", kb: 8, changed: 45)
        try mac.file("~/Library/Application Support/com.recent.app/big.bin", kb: 8000, changed: 45)
        // None of these may show up.
        try mac.file("~/Library/Preferences/com.apple.finder.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/com.google.Keystone.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/com.vpn.client.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Application Support/com.vercel.cli/auth.json", kb: 6000, changed: 900)
        try mac.file("~/Library/Application Support/Printers/settings.bin", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/com.inuse.now.plist", kb: 6000, changed: 1)
        try mac.file("~/Library/Preferences/com.elsewhere.app.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/com.opened.app.plist", kb: 6000, changed: 900)
        // Part of macOS, but without an Apple ID.
        try mac.file("/System/Library/LaunchDaemons/org.cups.cupsd.plist", changed: 400)
        try mac.file("~/Library/Preferences/org.cups.PrintingPrefs.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/is.workflow.my.app.plist", kb: 6000, changed: 900)
        // Shared folders: one of Apple's, and one that doesn't tell which app it was for.
        try mac.file("~/Library/Preferences/group.com.apple.mail.plist", kb: 6000, changed: 900)
        try mac.file("~/Library/Preferences/ABCDE12345.group.com.sharing.family.plist", kb: 6000, changed: 900)
        // Java programs name their settings like this. It isn't an app's ID.
        try mac.file("~/Library/Preferences/jetbrains.ai.csat.plist", kb: 6000, changed: 900)
        // A plug-in for music apps, in its maker's own folder.
        try mac.file("/Library/Audio/Plug-Ins/VST3/Reverb Company/Hall.vst3/Contents/Info.plist", text: #"<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.reverbs.hall</string></dict></plist>"#)
        try mac.file("~/Library/Preferences/com.reverbs.hall.plist", kb: 6000, changed: 900)

        let group = Everyday.leftovers(mac.look(open: ["com.opened.app"], registered: ["com.elsewhere.app"]))
        #expect(group.items.map(\.name) == ["Sketch3", "Recent"])
        #expect(group.items[0].isOn && !group.items[1].isOn)
        #expect(group.items[0].removal.targets.count == 3)
        #expect(group.items[0].note == "Not used for 10 months")
        expectAllowed(group, mac)
    }

    @Test func findsOldLogs() throws {
        let mac = try FakeMac()
        try mac.file("~/Library/Logs/App One/log.txt", kb: 300, changed: 40)
        try mac.file("~/Library/Logs/two.log", kb: 200, changed: 40)
        try mac.file("~/Library/Logs/App One/today.txt", kb: 300)
        for i in 0..<3 { try mac.file("~/Library/Logs/DiagnosticReports/crash \(i).ips", kb: 20, changed: 30) }
        let group = Everyday.logs(mac.look())
        #expect(group.items.map(\.note) == ["2 apps, older than a week", "3 reports, older than a week"])
        #expect(!group.items.flatMap { $0.removal.targets }.contains { $0.path.contains("today") })
        expectAllowed(group, mac)
    }

    @Test func offersOnlyHistoryAndCookies() throws {
        let mac = try FakeMac()
        try mac.app("Google Chrome", "com.google.Chrome")
        try mac.app("Firefox", "org.mozilla.firefox")
        let profile = "~/Library/Application Support/Google/Chrome/Default"
        for name in ["History", "Cookies", "Bookmarks", "Login Data", "Web Data", "Preferences", "Local Storage/leveldb/1"] { try mac.file("\(profile)/\(name)", kb: 100) }
        try mac.file("~/Library/Application Support/Google/Chrome/Profile 2/Network/Cookies", kb: 100)
        try mac.file("~/Library/Application Support/Firefox/Profiles/abc.default/places.sqlite", kb: 100)
        try mac.file("~/Library/Application Support/Firefox/Profiles/abc.default/cookies.sqlite", kb: 100)
        try mac.file("~/Library/Safari/History.db", kb: 100)
        try mac.file("~/Library/Safari/Bookmarks.plist", kb: 100)

        let group = Everyday.browsers(mac.look())
        let names = Set(group.items.flatMap { $0.removal.targets }.map(\.path.lastPathName))
        #expect(names == ["History", "Cookies", "cookies.sqlite", "History.db"])
        #expect(group.items.count == 3 && group.items.allSatisfy { !$0.isOn })
        if case .forGood = group.items[0].removal {} else { Issue.record("browser data can't be put back") }
        expectAllowed(group, mac)
        #expect(Everyday.browsers(mac.look(open: ["com.google.Chrome"])).items.first { $0.id.contains("Chrome") }?.isLocked == true)
        #expect(!Everyday.browsers(mac.look(hasFullAccess: false)).items.contains { $0.name == "Safari" })
    }

    @Test func listsTheTrashButNotItsOwnCleanups() async throws {
        let mac = try FakeMac()
        try mac.file("~/.Trash/Movie export.mov", kb: 120_000, added: 40)
        for i in 0..<5 { try mac.file("~/.Trash/note \(i).txt", kb: 4, added: Double(i)) }
        try mac.file("~/Library/Caches/com.music/a.bin", kb: 500)
        let record = try #require(await mac.cleaner().clean(title: "x", parts: [], batches: [Batch(targets: [mac.target("~/Library/Caches/com.music")], approved: ["~/Library/Caches/*"])], protected: [], keep: true))
        let group = Everyday.trash(mac.look(), except: [record])
        #expect(group.items.map(\.name) == ["Movie export.mov", "5 other items"])
        #expect(group.items[0].note == "In the Trash for 40 days")
        expectAllowed(group, mac)
        #expect(Everyday.trash(mac.look(hasFullAccess: false), except: []).items.isEmpty)
    }

    @Test func findsOpenedMailAttachments() throws {
        let mac = try FakeMac(), folder = "~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        try mac.file("\(folder)/AAA/old.pdf", kb: 900, changed: 500)
        try mac.file("\(folder)/BBB/new.pdf", kb: 400, changed: 20)
        let group = Everyday.mail(mac.look())
        #expect(group.items.map(\.name) == ["Opened over a year ago", "Opened this year"])
        expectAllowed(group, mac)
    }

    @Test(arguments: [("com.bohemiancoding.sketch3", "Sketch3"), ("com.hnc.Discord", "Discord"), ("com.example.photo-editor.mac", "Photo editor"), ("Slack", "Slack")])
    func namesAppsPlainly(id: String, name: String) { #expect(Everyday.friendlyName(id) == name) }

    @Test(arguments: [("com.a.b", true), ("com.apple", false), ("Google", false), ("notion.id", false), ("a b.c.d", false), ("org.x.y.z-1", true), ("1.2.3", false), ("company.thebrowser.Browser", true), ("jetbrains.ai.csat", false), ("main.kts.compiled.cache", false)])
    func recognisesIDs(name: String, expected: Bool) { #expect(Everyday.isID(name) == expected) }
}
