import Foundation

/// Finds what the Developer and AI screen offers.
nonisolated enum DeveloperTools {
    static func groups(_ mac: Mac) -> [JunkGroup] {
        [xcode(mac), android(mac), packages(mac), models(mac), docker(mac), simulators(mac), projects(mac), agents(mac)]
    }

    // MARK: Xcode

    static func xcode(_ mac: Mac) -> JunkGroup {
        let derived = "~/Library/Developer/Xcode/DerivedData", support = ["iOS", "watchOS", "tvOS", "visionOS", "macOS"].map { "~/Library/Developer/Xcode/\($0) DeviceSupport" }
        var group = JunkGroup(
            id: "xcode", name: "Xcode build files", symbol: "hammer", hue: .ocean,
            what: "Files Xcode makes while building your projects (DerivedData), and support files for iPhones you connected.",
            after: "Xcode makes them again. The next build of each project takes longer.",
            safety: .comesBack, isSuggested: true,
            places: [derived + "/*", "~/Library/Caches/com.apple.dt.Xcode/*"] + support.map { $0 + "/*" }
        )
        let lock = mac.isOpen("com.apple.dt.Xcode") ? "Quit Xcode first." : nil
        var shared: [Target] = [], small: [Target] = []
        for folder in mac.folders(in: derived) where folder.totals.bytes > 0 {
            guard let target = mac.target(folder.path) else { continue }
            if folder.name.hasSuffix(".noindex") { shared.append(target); continue }
            // Xcode leaves a nearly empty folder behind for every test run.
            if folder.totals.bytes < 100_000 { small.append(target); continue }
            let info = plist(folder.path + "/info.plist", mac)
            let project = (info?["WorkspacePath"] as? String).map { ($0.lastPathName as NSString).deletingPathExtension }
            let built = (info?["LastAccessedDate"] as? Date)?.stamp ?? folder.totals.newest, days = mac.daysAgo(built)
            // "Weather-bxkqzvprtmelnwfuagcdhisyoj" is the project name with a code behind it.
            let name = project ?? folder.name.replacing(/-[a-z]{28}$/, with: "")
            if let item = mac.item("xcode/\(folder.name)", name, "Last built \(ago(days))", [target], isOn: days >= 7, lock: lock) { group.items.append(item) }
        }
        shared += Everyday.contents(of: "~/Library/Caches/com.apple.dt.Xcode", mac)
        group.items.sort { $0.bytes > $1.bytes }
        if let item = mac.item("xcode/small", count(small.count, "other folder"), "Nearly empty", small, isOn: true, lock: lock) { group.items.append(item) }
        if let item = mac.item("xcode/shared", "Shared build files", "Used by all your projects", shared, isOn: true, lock: lock) { group.items.append(item) }
        for folder in support.flatMap({ mac.folders(in: $0) }) {
            let days = mac.daysAgo(folder.totals.newest)
            if let item = mac.item("xcode/\(folder.path)", "Device support, \(folder.name)", "Comes back when you connect that device", [mac.target(folder.path)].compactMap { $0 }, isOn: days >= 90, lock: lock) { group.items.append(item) }
        }
        return group
    }

    // MARK: Android

    static func android(_ mac: Mac) -> JunkGroup {
        let studio = "~/Library/Caches/Google/AndroidStudio*"
        var group = JunkGroup(
            id: "android", name: "Android and Gradle", symbol: "candybarphone", hue: .kelp,
            what: "Downloaded libraries and old build caches for Android projects.",
            after: "Gradle downloads them again on the next build.",
            safety: .comesBack, isSuggested: true,
            places: ["~/.gradle/caches/*", "~/.gradle/wrapper/dists/*", "~/.android/cache/*", "~/.android/build-cache/*", studio + "/*"]
        )
        func isOn(_ folders: [(name: String, path: String, totals: Totals)]) -> Bool { mac.daysAgo(folders.map(\.totals.newest).max() ?? 0) >= 7 }
        func targets(_ folders: [(name: String, path: String, totals: Totals)]) -> [Target] { folders.compactMap { mac.target($0.path) } }

        let caches = mac.folders(in: "~/.gradle/caches")
        let libraries = caches.filter { $0.name.hasPrefix("modules-") || $0.name.hasPrefix("jars-") }
        let builds = caches.filter { folder in !libraries.contains { $0.name == folder.name } }
        // The Gradle version used last is still needed.
        let versions = mac.folders(in: "~/.gradle/wrapper/dists").sorted { $0.totals.newest > $1.totals.newest }.dropFirst()
        // A build that's running reads from these.
        let lock = mac.isOpen("com.google.android.studio") ? "Quit Android Studio first." : nil
        group.items = [
            mac.item("android/libraries", "Downloaded libraries", "~/.gradle/caches", targets(libraries), isOn: isOn(libraries), lock: lock),
            mac.item("android/builds", "Build caches", builds.isEmpty ? "" : "Last used \(ago(mac.daysAgo(builds.map(\.totals.newest).max() ?? 0)))", targets(builds), isOn: isOn(builds), lock: lock),
            mac.item("android/versions", "Old Gradle versions", versions.map(\.name).prefix(3).joined(separator: ", "), targets(Array(versions)), isOn: true),
            mac.item("android/tools", "Android tool caches", "~/.android", ["cache", "build-cache"].flatMap { Everyday.contents(of: "~/.android/" + $0, mac) }, isOn: true),
        ].compactMap { $0 }

        // Android Studio makes a new cache folder for every version and leaves the old ones.
        let studios = mac.folders(in: "~/Library/Caches/Google").filter { $0.name.hasPrefix("AndroidStudio") }.sorted { $0.totals.newest > $1.totals.newest }
        for (index, folder) in studios.enumerated() {
            // Local history holds people's own edits, so it always stays.
            let inside = Everyday.contents(of: folder.path, mac).filter { $0.path.lastPathName != "LocalHistory" }
            let name = "Android Studio " + folder.name.dropFirst("AndroidStudio".count)
            if let item = mac.item("android/\(folder.name)", name, index == 0 ? "The version you use now" : "An older version", inside, isOn: index > 0, lock: index == 0 ? lock : nil) { group.items.append(item) }
        }
        return group
    }

    // MARK: Packages

    private static let stores: [(id: String, name: String, note: String, isOn: Bool, folders: [String])] = [
        ("npm", "npm", "~/.npm", true, ["~/.npm/_cacache", "~/.npm/_npx", "~/.npm/_logs"]),
        ("homebrew", "Homebrew", "Old downloads", true, ["~/Library/Caches/Homebrew"]),
        ("python", "pip and uv", "Python packages", true, ["~/Library/Caches/pip", "~/.cache/pip", "~/.cache/uv", "~/Library/Caches/uv", "~/Library/Caches/pypoetry"]),
        ("cocoapods", "CocoaPods", "Cached libraries", true, ["~/Library/Caches/CocoaPods"]),
        ("yarn", "Yarn", "JavaScript packages", true, ["~/Library/Caches/Yarn", "~/.yarn/berry/cache"]),
        ("pnpm", "pnpm", "JavaScript packages", true, ["~/Library/pnpm/store", "~/Library/Caches/pnpm", "~/.pnpm-store"]),
        ("bun", "Bun", "JavaScript packages", true, ["~/.bun/install/cache"]),
        ("deno", "Deno", "JavaScript packages", true, ["~/Library/Caches/deno"]),
        ("swift", "Swift packages", "Downloads for Swift projects", true, ["~/Library/Caches/org.swift.swiftpm"]),
        ("go", "Go", "Build cache and downloads", true, ["~/Library/Caches/go-build", "~/go/pkg/mod"]),
        ("rust", "Rust", "Downloads for Cargo projects", true, ["~/.cargo/registry/cache", "~/.cargo/registry/src", "~/.cargo/git/checkouts"]),
        ("php", "Composer", "PHP packages", true, ["~/Library/Caches/composer", "~/.composer/cache"]),
        ("dart", "Dart and Flutter", "Downloaded packages", true, ["~/.pub-cache/hosted"]),
        ("node", "Node and Electron", "Files for building add-ons", true, ["~/Library/Caches/node-gyp", "~/Library/Caches/electron", "~/Library/Caches/electron-builder", "~/Library/Caches/typescript"]),
        ("browsers", "Test browsers", "Used by Playwright, Puppeteer and Cypress", false, ["~/Library/Caches/ms-playwright", "~/.cache/puppeteer", "~/Library/Caches/Cypress"]),
    ]

    static func packages(_ mac: Mac) -> JunkGroup {
        var group = JunkGroup(
            id: "packages", name: "Package downloads", symbol: "cube.box", hue: .amber,
            what: "Copies of packages kept by npm, Homebrew, pip, CocoaPods and other tools.",
            after: "They download again when a project needs them.",
            safety: .comesBack, isSuggested: true, places: stores.flatMap(\.folders)
        )
        for store in stores {
            let targets = store.folders.compactMap { mac.folder($0) == nil ? nil : mac.target($0) }
            // pnpm, uv and Bun share their files with projects, so what comes back can be far less than what's there.
            if let item = mac.item("packages/\(store.id)", store.name, store.note, targets, isOn: store.isOn), item.bytes >= 5_000_000 { group.items.append(item) }
        }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    // MARK: AI models

    static func models(_ mac: Mac) -> JunkGroup {
        let studios = ["~/.lmstudio/models", "~/.cache/lm-studio/models"]
        var group = JunkGroup(
            id: "models", name: "AI models", symbol: "brain", hue: .violet,
            what: "Language models you downloaded to run on this Mac.",
            after: "Download them again from the app or site they came from if you need them.",
            safety: .canPutBack,
            places: ["~/.ollama/models/manifests/*/*/*/*", "~/.ollama/models/blobs/sha256-*", "~/.cache/huggingface/hub/models--*", "~/.cache/whisper/*.pt", "~/Library/Application Support/nomic.ai/GPT4All/*.gguf"]
                + studios.map { $0 + "/*/*" }
        )
        group.items = ollama(mac)
        for studio in studios {
            for model in mac.folders(in: studio).flatMap({ mac.folders(in: $0.path) }) {
                if let item = mac.item("models/\(model.path)", model.name, "LM Studio, \(used(model.totals, mac))", [mac.target(model.path)].compactMap { $0 }) { group.items.append(item) }
            }
        }
        for model in mac.folders(in: "~/.cache/huggingface/hub") where model.name.hasPrefix("models--") {
            let name = model.name.dropFirst("models--".count).replacing("--", with: "/")
            if let item = mac.item("models/\(model.path)", String(name.split(separator: "/").last ?? name[...]), "Hugging Face, \(used(model.totals, mac))", [mac.target(model.path)].compactMap { $0 }) { group.items.append(item) }
        }
        for (folder, ending, source) in [("~/.cache/whisper", "pt", "Whisper"), ("~/Library/Application Support/nomic.ai/GPT4All", "gguf", "GPT4All")] {
            guard let index = mac.folder(folder) else { continue }
            for file in mac.tree.files(in: index) where file.name.fileExtension == ending {
                let days = mac.daysAgo(max(file.touched, file.added))
                if let item = mac.item("models/\(folder)/\(file.name)", (file.name as NSString).deletingPathExtension, "\(source), used \(ago(days))", [Target(folder + "/" + file.name, bytes: file.bytes, in: mac.places)].compactMap { $0 }) { group.items.append(item) }
            }
        }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    private static func used(_ totals: Totals, _ mac: Mac) -> String { "used \(ago(mac.daysAgo(totals.newest)))" }

    /// Ollama keeps a small list of parts for each model. Parts that several models share stay until the last one goes.
    private static func ollama(_ mac: Mac) -> [JunkItem] {
        let base = "~/.ollama/models"
        var lists: [(file: Target, parts: Set<String>)] = []
        for folder in FileManager.default.names(in: mac.places.real(base)) where folder.hasPrefix("manifests") {
            for name in FileManager.default.names(below: mac.places.real("\(base)/\(folder)")) where name.lastPathName != ".DS_Store" {
                guard let file = Target("\(base)/\(folder)/\(name)", in: mac.places), !file.isFolder else { continue }
                // One list that can't be read is enough to not know which parts are still needed.
                guard let data = FileManager.default.contents(atPath: mac.places.real(file.path)) else { return [] }
                lists.append((file, Set(String(decoding: data, as: UTF8.self).matches(of: /sha256[:-]([0-9a-f]{64})/).map { "sha256-\($0.1)" })))
            }
        }
        return lists.compactMap { model in
            let names = mac.places.short(model.file.path).dropFirst(base.count + 1).split(separator: "/")
            guard names.count == 5, names[0] == "manifests" else { return nil }
            let others = lists.filter { $0.file.path != model.file.path }.reduce(into: Set<String>()) { $0.formUnion($1.parts) }
            let parts = model.parts.subtracting(others).sorted().compactMap { Target("\(base)/blobs/\($0)", in: mac.places) }
            guard !parts.isEmpty else { return nil }
            let days = mac.daysAgo(parts.map(\.modified).max() ?? 0)
            return mac.item("models/ollama/\(names[1...].joined(separator: "/"))", "\(names[3]):\(names[4])", "Ollama, downloaded \(ago(days))", [model.file] + parts)
        }
    }

    // MARK: Docker

    static let dockerGroup = JunkGroup(
        id: "docker", name: "Docker", symbol: "shippingbox", hue: .lagoon,
        what: "Images and build cache that no container is using.",
        after: "Docker removes these itself, so they can't go to the Trash. It downloads or builds them again when needed.",
        safety: .goneForGood
    )

    static func docker(_ mac: Mac) -> JunkGroup {
        var group = dockerGroup
        struct Line: Decodable {
            var kind: String, size: String, reclaimable: String, total: String?, active: String?
            enum CodingKeys: String, CodingKey { case kind = "Type", size = "Size", reclaimable = "Reclaimable", total = "TotalCount", active = "Active" }
        }
        guard let tool = mac.tools.find("docker"), let answer = mac.tools.run(Command(tool: tool, arguments: ["system", "df", "--format", "{{json .}}"]), 8), answer.isFine else { return group }
        for text in answer.output.split(separator: "\n") {
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(text.utf8)) else { continue }
            let free = bytes(line.reclaimable), unused = max(0, (Int(line.total ?? "") ?? 0) - (Int(line.active ?? "") ?? 0))
            switch line.kind {
            case "Images" where free > 0:
                group.items.append(JunkItem(id: "docker/images", name: "Unused images", note: count(unused, "image"), bytes: free, removal: .command(Command(tool: tool, arguments: ["image", "prune", "--all", "--force"]))))
            case "Build Cache" where free > 0:
                group.items.append(JunkItem(id: "docker/cache", name: "Build cache", note: "Docker makes it again", bytes: free, removal: .command(Command(tool: tool, arguments: ["builder", "prune", "--all", "--force"]))))
            case "Local Volumes" where bytes(line.size) > 0:
                group.items.append(JunkItem(id: "docker/volumes", name: "Volumes", note: "These can hold your databases", bytes: bytes(line.size), lock: "LowTide never removes this.", removal: .trash([])))
            default: break
            }
        }
        return group
    }

    /// Reads sizes the way Docker writes them: "9.1GB (80%)".
    static func bytes(_ text: String) -> Int64 {
        guard let found = text.firstMatch(of: /([0-9.]+) ?([kKMGT]?)i?B/), let number = Double(found.1) else { return 0 }
        let unit: Double = switch found.2.lowercased() { case "k": 1e3; case "m": 1e6; case "g": 1e9; case "t": 1e12; default: 1 }
        return Int64(number * unit)
    }

    /// What Docker says it freed: "Total reclaimed space: 9.1GB" or "Total: 3.1GB".
    static func reclaimed(_ output: String) -> Int64? {
        output.matches(of: /Total(?: reclaimed space)?:\s*([0-9.]+ ?[kKMGT]?i?B)/).last.map { bytes(String($0.1)) }
    }

    // MARK: Simulators

    static let simulatorGroup = JunkGroup(
        id: "simulators", name: "iPhone simulators", symbol: "iphone", hue: .rose,
        what: "iOS versions used to test apps in Xcode.",
        after: "Xcode removes these itself, so they can't go to the Trash. You can download them again.",
        safety: .goneForGood
    )

    static func simulators(_ mac: Mac) -> JunkGroup {
        var group = simulatorGroup
        // Reading this list doesn't start any of Xcode's tools, which would set themselves up first.
        let images = plist("/Library/Developer/CoreSimulator/Images/images.plist", mac)?["images"] as? [Any] ?? []
        guard !images.isEmpty, let xcrun = mac.tools.find("xcrun"), let xcodebuild = mac.tools.find("xcodebuild"),
              mac.tools.run(Command(tool: xcodebuild, arguments: ["-checkFirstLaunchStatus"]), 10)?.isFine == true,
              let answer = mac.tools.run(Command(tool: xcrun, arguments: ["simctl", "runtime", "list", "-j"]), 20), answer.isFine else { return group }

        struct Runtime: Decodable { var version: String?; var platformIdentifier: String?; var sizeBytes: Int64?; var lastUsedAt: String?; var deletable: Bool?; var identifier: String?; var runtimeIdentifier: String? }
        guard let runtimes = try? JSONDecoder().decode([String: Runtime].self, from: Data(answer.output.utf8)) else { return group }
        let used = usedRuntimes(mac)
        for (id, runtime) in runtimes where runtime.deletable != false {
            let platform = switch runtime.platformIdentifier ?? "" {
            case let name where name.contains("iphone"): "iOS"
            case let name where name.contains("watch"): "watchOS"
            case let name where name.contains("appletv"): "tvOS"
            case let name where name.contains("xr"): "visionOS"
            default: "Simulator"
            }
            let last = runtime.lastUsedAt.flatMap { try? Date($0, strategy: .iso8601) }.map { mac.daysAgo($0.stamp) }
            let isBooted = used.contains(runtime.runtimeIdentifier ?? "")
            group.items.append(JunkItem(
                id: "simulators/\(id)", name: "\(platform) \(runtime.version ?? "")",
                note: isBooted ? "In use" : last.map { "Last used \(ago($0))" } ?? "Not used yet",
                bytes: runtime.sizeBytes ?? 0, lock: isBooted ? "A simulator with this version is open." : nil,
                removal: .command(Command(tool: xcrun, arguments: ["simctl", "runtime", "delete", runtime.identifier ?? id]))
            ))
        }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    /// The iOS versions of simulators that are running now.
    private static func usedRuntimes(_ mac: Mac) -> Set<String> {
        Set(mac.folders(in: "~/Library/Developer/CoreSimulator/Devices").compactMap { device in
            guard let info = plist(device.path + "/device.plist", mac), info["state"] as? Int == 3 else { return nil }
            return info["runtime"] as? String
        })
    }

    // MARK: Old projects

    /// Folders that a single command brings back, and the file that proves which command.
    private static let dependencies: [(folder: String, proof: [String])] = [
        ("node_modules", ["package.json"]), ("Pods", ["Podfile"]), ("target", ["Cargo.toml"]),
        (".venv", ["requirements.txt", "pyproject.toml", "Pipfile"]), ("venv", ["requirements.txt", "pyproject.toml", "Pipfile"]),
    ]

    static func projects(_ mac: Mac) -> JunkGroup {
        var group = JunkGroup(
            id: "projects", name: "Old project folders", symbol: "folder", hue: .coral,
            what: "Dependency folders, like node_modules, in projects you haven't opened for 6 months.",
            after: "Your code stays. Run the install command to get them back.",
            safety: .comesBack, places: dependencies.map { "~/**/\($0.folder)" }
        )
        guard let home = mac.folder("~") else { return group }
        let proofs = Dictionary(uniqueKeysWithValues: dependencies.map { ($0.folder, $0.proof) })
        var found: [String: (targets: [Target], days: Int)] = [:]

        mac.tree.walk(home) { index in
            let name = mac.tree.name(index)
            if index == home { return true }
            if let proof = proofs[name] {
                let project = mac.tree.parent(index), path = mac.tree.path(project), names = FileManager.default.names(in: mac.places.real(path))
                guard project != home, proof.contains(where: names.contains) else { return false }
                let days = mac.daysAgo(lastWork(in: project, path, names, mac))
                if days >= 180, mac.tree.totals[index].bytes >= 5_000_000, let target = mac.target(path + "/" + name) {
                    found[path, default: ([], days)].targets.append(target)
                }
                return false
            }
            // Hidden folders and the Library belong to tools and apps, not to someone's projects.
            return !name.hasPrefix(".") && !(name == "Library" && mac.tree.parent(index) == home) && !mac.places.isPackage(name)
        }
        let all = found.sorted { $0.value.targets.reduce(0) { $0 + $1.bytes } > $1.value.targets.reduce(0) { $0 + $1.bytes } }
        for (path, one) in all.prefix(8) {
            if let item = mac.item("projects/\(path)", path.lastPathName, "Opened \(ago(one.days))", one.targets) { group.items.append(item) }
        }
        group.items.sort { $0.bytes > $1.bytes }
        let rest = all.dropFirst(8)
        if let item = mac.item("projects/rest", count(rest.count, "more project"), "Not opened for 6 months or more", rest.flatMap(\.value.targets)) { group.items.append(item) }
        return group
    }

    /// When someone last worked on a project, not counting its dependencies.
    private static func lastWork(in project: Int, _ path: String, _ names: [String], _ mac: Mac) -> UInt32 {
        var newest: UInt32 = 0
        for folder in mac.tree.folders(in: project) where !dependencies.contains(where: { $0.folder == mac.tree.name(folder) }) { newest = max(newest, mac.tree.totals[folder].newest) }
        for name in names where name != ".DS_Store" {
            if let file = Target(path + "/" + name, in: mac.places), !file.isFolder { newest = max(newest, file.modified) }
        }
        return newest
    }

    // MARK: AI coding tools

    static func agents(_ mac: Mac) -> JunkGroup {
        let image = "~/Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img"
        var group = JunkGroup(
            id: "agents", name: "AI coding tools", symbol: "terminal", hue: .stone,
            what: "Old sessions and downloads from Claude Code, Codex and the Claude app.",
            after: "You lose the history of old sessions, not your code. Downloads come back when needed.",
            safety: .canPutBack,
            places: ["~/.claude/projects/*/*.jsonl", "~/.codex/sessions/**/*.jsonl", "~/.cache/codex-runtimes/*", image]
        )
        func oldSessions(_ folder: String, _ isSession: (String) -> Bool) -> [Target] {
            FileManager.default.names(below: mac.places.real(folder)).filter { $0.hasSuffix(".jsonl") && isSession($0) }.compactMap { Target(folder + "/" + $0, in: mac.places) }.filter { mac.daysAgo($0.modified) >= 90 }
        }
        let claude = oldSessions("~/.claude/projects") { $0.split(separator: "/").count == 2 }, codex = oldSessions("~/.codex/sessions") { _ in true }
        group.items = [
            mac.item("agents/claude", "Claude Code", "\(count(claude.count, "session")) older than 90 days", claude),
            mac.item("agents/codex", "Codex", "\(count(codex.count, "session")) older than 90 days", codex),
            mac.item("agents/runtimes", "Codex downloads", "Tools it downloads when needed", Everyday.contents(of: "~/.cache/codex-runtimes", mac), lock: mac.isOpen("com.openai.codex") ? "Quit Codex first." : nil),
            mac.item("agents/image", "Claude app work space", "A download the app uses to run tasks", [Target(image, in: mac.places)].compactMap { $0 }, lock: mac.isOpen("com.anthropic.claudefordesktop") ? "Quit Claude first." : nil),
        ].compactMap { $0 }
        group.items.sort { $0.bytes > $1.bytes }
        return group
    }

    private static func plist(_ path: String, _ mac: Mac) -> [String: Any]? {
        FileManager.default.contents(atPath: mac.places.real(path)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }
}

nonisolated extension Places {
    private static let packages: Set<String> = [
        "app", "photoslibrary", "photolibrary", "aplibrary", "fcpbundle", "imovielibrary", "logicx", "band", "utm", "pvm", "vmwarevm", "sparsebundle", "xcarchive", "bundle", "framework",
        "xcodeproj", "xcworkspace", "playground", "rtfd", "pages", "numbers", "key", "tvlibrary", "musiclibrary", "theater", "appex", "xpc", "plugin", "kext", "prefpane", "component", "vst", "vst3", "lrdata", "cocatalog",
    ]
    /// Folders that Finder shows as a single item.
    func isPackage(_ name: String) -> Bool { Self.packages.contains(name.fileExtension) }
}
