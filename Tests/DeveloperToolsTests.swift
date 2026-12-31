import Foundation
import Testing

/// Answers like the real tools would, and remembers what it was asked to do.
nonisolated final class FakeTools: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    var answers: [String: String] = [:]
    var asked: [[String]] { lock.withLock { calls } }

    var tools: Tools {
        Tools(
            run: { [self] command, _ in
                lock.withLock { calls.append([command.tool.lastPathName] + command.arguments) }
                let line = ([command.tool.lastPathName] + command.arguments).joined(separator: " ")
                guard let match = answers.keys.filter({ line.hasPrefix($0) }).max(by: { $0.count < $1.count }) else { return nil }
                return Tools.Answer(status: 0, output: answers[match] ?? "")
            },
            find: { [self] name in answers.keys.contains { $0.hasPrefix(name) } ? "/fake/\(name)" : nil }
        )
    }
}

struct DeveloperToolsTests {
    @Test func findsXcodeBuildFiles() throws {
        let mac = try FakeMac(), derived = "~/Library/Developer/Xcode/DerivedData"
        try mac.file("\(derived)/Storefront-abcdefghijklmnopqrstuvwxyzab/Build/a.o", kb: 900, changed: 21)
        let info: [String: Any] = ["WorkspacePath": "/Users/tester/Code/Weather widget.xcodeproj", "LastAccessedDate": Date.now.addingTimeInterval(-60 * 86_400)]
        try mac.file("\(derived)/Weather_widget-abcdefghijklmnopqrstuvwxyzab/Build/b.o", kb: 700, changed: 1)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: mac.places.url("\(derived)/Weather_widget-abcdefghijklmnopqrstuvwxyzab/info.plist"))
        try mac.file("\(derived)/Fresh-abcdefghijklmnopqrstuvwxyzab/Build/c.o", kb: 500, changed: 0)
        try mac.file("\(derived)/ModuleCache.noindex/x.pcm", kb: 300)
        for number in 0..<3 { try mac.file("\(derived)/Test-\(number)/TestResults/metadata.db", kb: 4) }
        try mac.file("~/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 26.1/Symbols/x", kb: 200, changed: 200)
        try mac.file("~/Library/Developer/Xcode/Archives/2026-01-01/App.xcarchive/x", kb: 900, changed: 300)

        let group = DeveloperTools.xcode(mac.look())
        #expect(group.items.map(\.name) == ["Storefront", "Weather widget", "Fresh", "3 other folders", "Shared build files", "Device support, iPhone17,1 26.1"])
        #expect(group.items.map(\.isOn) == [true, true, false, true, true, true])
        #expect(group.items[1].note == "Last built 2 months ago")
        #expect(!group.items.flatMap { $0.removal.targets }.contains { $0.path.contains("Archives") })
        expectAllowed(group, mac)
        #expect(DeveloperTools.xcode(mac.look(open: ["com.apple.dt.Xcode"])).items.allSatisfy { $0.isLocked })
    }

    @Test func findsAndroidFilesButKeepsSettingsAndLocalHistory() throws {
        let mac = try FakeMac()
        try mac.file("~/.gradle/gradle.properties", kb: 1)
        try mac.file("~/.gradle/caches/modules-2/lib.jar", kb: 900, changed: 30)
        try mac.file("~/.gradle/caches/8.7/transforms/x", kb: 500, changed: 30)
        try mac.file("~/.gradle/wrapper/dists/gradle-8.7-bin/x/gradle.zip", kb: 400, changed: 200)
        try mac.file("~/.gradle/wrapper/dists/gradle-9.1-bin/x/gradle.zip", kb: 400, changed: 3)
        try mac.file("~/Library/Caches/Google/AndroidStudio2026.1/index/x", kb: 800, changed: 100)
        try mac.file("~/Library/Caches/Google/AndroidStudio2026.1/LocalHistory/changes.db", kb: 100, changed: 100)
        try mac.file("~/Library/Caches/Google/AndroidStudio2026.2/index/x", kb: 800, changed: 1)
        try mac.file("~/Library/Caches/Google/Chrome/x", kb: 800)

        let group = DeveloperTools.android(mac.look()), paths = group.items.flatMap { $0.removal.targets }.map(\.path)
        #expect(group.items.map(\.name) == ["Downloaded libraries", "Build caches", "Old Gradle versions", "Android Studio 2026.2", "Android Studio 2026.1"])
        #expect(group.items.map(\.isOn) == [true, true, true, false, true])
        #expect(!paths.contains { $0.contains("LocalHistory") || $0.contains("gradle.properties") || $0.contains("Chrome") || $0.contains("gradle-9.1") })
        expectAllowed(group, mac)
        let whileOpen = DeveloperTools.android(mac.look(open: ["com.google.android.studio"]))
        #expect(whileOpen.items.filter(\.isLocked).map(\.name) == ["Downloaded libraries", "Build caches", "Android Studio 2026.2"])
    }

    /// pnpm, uv and Bun lend files to projects instead of copying them.
    @Test func promisesOnlyWhatComesBack() async throws {
        let mac = try FakeMac(), store = "~/Library/pnpm/store", project = "~/Code/shop/node_modules"
        try mac.file("\(store)/v10/unused", kb: 9000)
        try mac.file("\(store)/v10/copied", kb: 20_000)
        try mac.file("\(store)/v10/linked", kb: 6000)
        try mac.make(project)
        #expect(clonefile(mac.places.real("\(store)/v10/copied"), mac.places.real("\(project)/copied"), 0) == 0)
        #expect(link(mac.places.real("\(store)/v10/linked"), mac.places.real("\(project)/linked")) == 0)
        try mac.file("~/.npm/_cacache/x", kb: 12_000)

        let group = DeveloperTools.packages(mac.look())
        #expect(group.items.map(\.name) == ["npm", "pnpm"])
        #expect(abs(group.items[1].bytes - 9_000_000) < 50_000 && group.items[1].bytes == group.items[1].removal.targets[0].bytes)
        let cleaner = mac.cleaner(), record = try #require(await cleaner.run(CleanupPlan([group]), keep: true, protected: []).first)
        #expect(abs(record.bytes - 21_000_000) < 100_000 && abs(record.bytes - record.estimated) < 50_000, "the receipt says the same")
        #expect(mac.exists("\(project)/copied") && mac.exists("\(project)/linked") && !mac.exists(store))

        // Copies that go together do count.
        try mac.file("~/Library/Developer/Xcode/DerivedData/App/a", kb: 7000, changed: 30)
        #expect(clonefile(mac.places.real("~/Library/Developer/Xcode/DerivedData/App/a"), mac.places.real("~/Library/Developer/Xcode/DerivedData/App/b"), 0) == 0)
        let xcode = DeveloperTools.xcode(mac.look())
        #expect(abs(xcode.bytes - 7_000_000) < 50_000)
        let removed = try #require(await cleaner.run(CleanupPlan([xcode].map { group in var group = group; group.items[0].isOn = true; return group }), keep: true, protected: []).first)
        #expect(abs(removed.bytes - 7_000_000) < 50_000)
    }

    @Test func findsPackageDownloads() throws {
        let mac = try FakeMac()
        try mac.file("~/.npm/_cacache/content/x", kb: 9000)
        try mac.file("~/.npm/config-with-token", kb: 9000)
        try mac.file("~/Library/Caches/Homebrew/downloads/x", kb: 7000)
        try mac.file("~/Library/Caches/ms-playwright/chromium/x", kb: 6000)
        try mac.file("~/Library/Caches/pip/x", kb: 100)
        try mac.file("~/.m2/repository/mine.jar", kb: 9000)
        let group = DeveloperTools.packages(mac.look())
        #expect(group.items.map(\.name) == ["npm", "Homebrew", "Test browsers"])
        #expect(group.items.map(\.isOn) == [true, true, false])
        #expect(!group.items.flatMap { $0.removal.targets }.contains { $0.path.contains("token") || $0.path.contains(".m2") })
        expectAllowed(group, mac)
    }

    @Test func findsModelsAndKeepsSharedParts() throws {
        let mac = try FakeMac(), base = "~/.ollama/models"
        func part(_ letter: Character) -> String { String(repeating: letter, count: 64) }
        for (letter, kb) in [("a", 900), ("b", 700), ("c", 50), ("d", 1), ("e", 1)] { try mac.file("\(base)/blobs/sha256-\(part(Character(letter)))", kb: kb, changed: 120) }
        func list(_ config: Character, _ layers: [Character]) -> String {
            #"{"schemaVersion":2,"config":{"digest":"sha256:\#(part(config))","size":1},"layers":[\#(layers.map { #"{"digest":"sha256:\#(part($0))","size":1}"# }.joined(separator: ","))]}"#
        }
        try mac.file("\(base)/manifests/registry.ollama.ai/library/qwen3/14b", text: list("d", ["a", "c"]))
        try mac.file("\(base)/manifests/registry.ollama.ai/library/llama3/8b", text: list("e", ["b", "c"]))
        try mac.file("~/.lmstudio/models/google/gemma-3-12b/model.gguf", kb: 800, changed: 180)
        try mac.file("~/.cache/huggingface/hub/models--Systran--whisper-base/blobs/x", kb: 300, changed: 40)
        try mac.file("~/.cache/huggingface/token", kb: 1)

        let group = DeveloperTools.models(mac.look())
        #expect(group.items.map(\.name) == ["qwen3:14b", "gemma-3-12b", "llama3:8b", "whisper-base"])
        #expect(group.items.allSatisfy { !$0.isOn })
        #expect(group.items[1].note == "LM Studio, used 6 months ago")
        let paths = group.items.flatMap { $0.removal.targets }.map(\.path)
        #expect(!paths.contains { $0.contains(part("c")) || $0.hasSuffix("/token") }, "a part two models share must stay")
        #expect(group.items[0].removal.targets.count == 3)
        expectAllowed(group, mac)

        // Lists of another kind count too, and a list that can't be read stops it, because it may need any part.
        try mac.file("\(base)/manifests-v2/some/other/list", text: list("d", ["a"]))
        #expect(DeveloperTools.models(mac.look()).items.map(\.name) == ["gemma-3-12b", "llama3:8b", "whisper-base"])
        try mac.file("\(base)/manifests/hf.co/someone/secret/latest", text: "")
        chmod(mac.places.real("\(base)/manifests/hf.co/someone/secret/latest"), 0)
        #expect(DeveloperTools.models(mac.look()).items.map(\.name) == ["gemma-3-12b", "whisper-base"])
    }

    @Test func asksDockerButNeverOffersVolumes() throws {
        let mac = try FakeMac(), fake = FakeTools()
        fake.answers["docker system df"] = """
        {"Active":"3","Reclaimable":"9.1GB (80%)","Size":"11.2GB","TotalCount":"14","Type":"Images"}
        {"Active":"1","Reclaimable":"0B (0%)","Size":"12kB","TotalCount":"3","Type":"Containers"}
        {"Active":"2","Reclaimable":"3.5GB (90%)","Size":"3.8GB","TotalCount":"6","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"3.1GB","Size":"3.1GB","TotalCount":"120","Type":"Build Cache"}
        """
        let group = DeveloperTools.docker(mac.look(tools: fake.tools))
        #expect(group.items.map(\.name) == ["Unused images", "Volumes", "Build cache"])
        #expect(group.items[0].bytes == 9_100_000_000 && group.items[0].note == "11 images")
        #expect(group.items[1].isLocked && group.items[1].removal == .trash([]))
        #expect(fake.asked == [["docker", "system", "df", "--format", "{{json .}}"]], "looking must not change anything")
        #expect(DeveloperTools.docker(mac.look()).items.isEmpty)
    }

    @Test func listsSimulatorsWithoutWakingXcodeForNothing() throws {
        let mac = try FakeMac(), fake = FakeTools()
        fake.answers["xcodebuild -checkFirstLaunchStatus"] = ""
        fake.answers["xcrun simctl runtime list -j"] = """
        {"AAA":{"identifier":"AAA","version":"26.5","platformIdentifier":"com.apple.platform.iphonesimulator","sizeBytes":8100000000,"lastUsedAt":"2026-01-15T10:00:00Z","deletable":true,"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5"},
         "BBB":{"identifier":"BBB","version":"27.0","platformIdentifier":"com.apple.platform.iphonesimulator","sizeBytes":7300000000,"deletable":true,"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0"},
         "CCC":{"identifier":"CCC","version":"27.0","platformIdentifier":"com.apple.platform.watchsimulator","sizeBytes":3000000000,"deletable":false}}
        """
        #expect(DeveloperTools.simulators(mac.look(tools: fake.tools)).items.isEmpty)
        #expect(fake.asked.isEmpty, "no simulators installed, so Xcode's tools stay off")

        func write(_ value: [String: Any], _ path: String) throws { try mac.make(path.parentPath); try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: mac.places.url(path)) }
        try write(["images": [["id": "AAA"], ["id": "BBB"]]], "/Library/Developer/CoreSimulator/Images/images.plist")
        try write(["state": 3, "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-27-0"], "~/Library/Developer/CoreSimulator/Devices/X/device.plist")
        let group = DeveloperTools.simulators(mac.look(tools: fake.tools))
        #expect(group.items.map(\.name) == ["iOS 26.5", "iOS 27.0"])
        #expect(!group.items[0].isLocked && group.items[1].isLocked)
        #expect(group.items[0].removal == .command(Command(tool: "/fake/xcrun", arguments: ["simctl", "runtime", "delete", "AAA"])))
    }

    @Test func findsOldProjects() throws {
        let mac = try FakeMac()
        func project(_ path: String, _ days: Double, folder: String = "node_modules", proof: String = "package.json") throws {
            try mac.file("\(path)/\(proof)", text: "{}", changed: days)
            try mac.file("\(path)/src/main.js", text: "x", changed: days)
            // Installing the packages again last week doesn't mean someone worked on it.
            try mac.file("\(path)/\(folder)/lib/index.bin", kb: 6000, changed: 5)
        }
        try project("~/Code/portfolio-2024", 420)
        try project("~/Code/shop", 250)
        try project("~/Code/today", 0)
        try project("~/Code/rusty", 300, folder: "target", proof: "Cargo.toml")
        try mac.file("~/Code/not a project/node_modules/x.bin", kb: 6000, changed: 900)
        try mac.file("~/.vscode/extensions/thing/package.json", text: "{}", changed: 900)
        try mac.file("~/.vscode/extensions/thing/node_modules/x.bin", kb: 6000, changed: 900)
        try mac.file("~/Library/Tool/package.json", text: "{}", changed: 900)
        try mac.file("~/Library/Tool/node_modules/x.bin", kb: 6000, changed: 900)

        let group = DeveloperTools.projects(mac.look())
        #expect(Set(group.items.map(\.name)) == ["portfolio-2024", "shop", "rusty"])
        #expect(group.items.first { $0.name == "portfolio-2024" }?.note == "Opened over a year ago")
        #expect(group.items.allSatisfy { !$0.isOn })
        expectAllowed(group, mac)
    }

    @Test func findsOldSessionsButKeepsMemories() throws {
        let mac = try FakeMac()
        try mac.file("~/.claude/projects/-Users-tester-Code/old.jsonl", kb: 300, changed: 120)
        try mac.file("~/.claude/projects/-Users-tester-Code/new.jsonl", kb: 300, changed: 2)
        try mac.file("~/.claude/projects/-Users-tester-Code/memory/MEMORY.md", kb: 3, changed: 300)
        try mac.file("~/.claude/settings.json", kb: 1, changed: 300)
        try mac.file("~/.codex/sessions/2026/05/01/rollout.jsonl", kb: 200, changed: 200)
        try mac.file("~/.codex/auth.json", kb: 1, changed: 300)
        try mac.file("~/.cache/codex-runtimes/one/bin", kb: 100)
        let group = DeveloperTools.agents(mac.look())
        #expect(group.items.map(\.name) == ["Claude Code", "Codex", "Codex downloads"])
        #expect(group.items[0].note == "1 session older than 90 days")
        #expect(group.items.flatMap { $0.removal.targets }.map(\.path.lastPathName) == ["old.jsonl", "rollout.jsonl", "one"])
        expectAllowed(group, mac)
    }

    @Test(arguments: [("9.1GB (80%)", 9_100_000_000), ("0B", 0), ("512MB", 512_000_000), ("12kB", 12_000), ("1.5TB", 1_500_000_000_000), ("", 0), ("1.2GiB", 1_200_000_000)])
    func readsDockerSizes(text: String, expected: Int64) { #expect(DeveloperTools.bytes(text) == expected) }

    @Test func runsRealToolsWithATimeLimit() {
        let tools = Tools()
        #expect(tools.run(Command(tool: "/bin/echo", arguments: ["hello"]), 5) == .init(status: 0, output: "hello\n"))
        let began = ContinuousClock.now
        #expect(tools.run(Command(tool: "/bin/sleep", arguments: ["20"]), 0.3) == nil)
        #expect(began.duration(to: .now) < .seconds(3))
        #expect(tools.run(Command(tool: "/not/there", arguments: []), 1) == nil)
        // More than fits in a pipe, so a careless reader would hang.
        #expect(tools.run(Command(tool: "/usr/bin/seq", arguments: ["1", "60000"]), 5)?.output.count ?? 0 > 300_000)
    }

    /// A tool can leave a helper running, or ignore being asked to stop. Neither may hold LowTide up.
    @Test func neverWaitsForHelpersOrStubbornTools() throws {
        let mac = try FakeMac(), tools = Tools(), began = ContinuousClock.now
        #expect(tools.run(Command(tool: "/bin/sh", arguments: ["-c", "sleep 9 & echo done; exit 3"]), 8) == .init(status: 3, output: "done\n"))
        #expect(began.duration(to: .now) < .seconds(3))
        try mac.make("~/Library")
        let note = mac.places.real("~/Library/number.txt")
        #expect(tools.run(Command(tool: "/bin/sh", arguments: ["-c", "trap '' TERM; echo $$ > \"$0\"; exec sleep 9", note]), 0.3) == nil)
        #expect(began.duration(to: .now) < .seconds(7))
        let number = try #require(Int32(String(contentsOfFile: note, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        usleep(200_000)
        #expect(kill(number, 0) != 0, "it's really stopped")
    }
}
