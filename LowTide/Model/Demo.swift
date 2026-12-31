import SwiftUI

/// Made-up data for trying LowTide out and for the pictures in the README. Nothing here comes from a real Mac.
/// The numbers agree across screens: the disk map adds up to the used space, and so do the growth lists.
nonisolated enum Demo {
    static func bytes(_ gb: Double) -> Int64 { Int64((gb * 1e9).rounded()) }
    static func memory(_ gb: Double) -> Int64 { Int64((gb * 1_073_741_824).rounded()) }

    static let used = 412.6
    static let space = DiskSpace(capacity: bytes(494.4), free: bytes(494.4 - used), available: bytes(494.4 - used), dataUsed: bytes(used - 15))

    // MARK: Apps

    private static func app(_ name: String, _ id: String, _ app: Double, _ data: Double, _ cache: Double, opened: Double, _ version: String, _ source: AppBundle.Source) -> InstalledApp {
        func target(_ gb: Double) -> [Target] { gb > 0 ? [Target(path: "/demo/\(id)", bytes: bytes(gb), fileID: 0, isFolder: true, modified: 0)] : [] }
        let bundle = AppBundle(id: id, name: name, path: "/demo/\(name).app", version: version, source: source, opened: .daysAgo(opened))
        return InstalledApp(bundle: bundle, app: target(app)[0], data: target(data), caches: target(cache))
    }

    static let apps = [
        app("Steam", "com.valvesoftware.steam", 0.4, 21.7, 0.5, opened: 214, "4.0", .website),
        app("Xcode", "com.apple.dt.Xcode", 11.9, 5.9, 0, opened: 0, "27.3", .appStore),
        app("GarageBand", "com.apple.garageband10", 1.2, 8.2, 0, opened: 431, "10.4.13", .appStore),
        app("iMovie", "com.apple.iMovieApp", 3.8, 0.1, 0, opened: 338, "10.4.4", .appStore),
        app("Spotify", "com.spotify.client", 0.4, 0.2, 2.9, opened: 1, "1.2.81", .website),
        app("Google Chrome", "com.google.Chrome", 0.7, 1.6, 1.7, opened: 0, "143.0", .website),
        app("Docker", "com.docker.docker", 2.1, 0.4, 0.2, opened: 2, "4.55", .homebrew),
        app("Slack", "com.tinyspeck.slackmacgap", 0.5, 0.5, 1.1, opened: 0, "4.47", .appStore),
        app("Figma", "com.figma.Desktop", 0.4, 0.7, 0.9, opened: 3, "126.1", .website),
        app("Keynote", "com.apple.iWork.Keynote", 0.8, 0.1, 0, opened: 247, "15.1", .appStore),
        app("Zoom", "us.zoom.xos", 0.4, 0.1, 0.1, opened: 19, "7.1", .website),
    ]

    static let updates = [
        AppUpdate(appID: "com.spotify.client", version: "1.2.84", way: .inApp), AppUpdate(appID: "com.google.Chrome", version: "144.0", way: .inApp),
        AppUpdate(appID: "com.docker.docker", version: "4.57", way: .homebrew("docker-desktop")), AppUpdate(appID: "com.figma.Desktop", version: "126.4", way: .inApp),
    ]

    static let startup = [
        StartupItem(id: "docker", name: "Docker", bundleID: "com.docker.docker", kind: "Starts when you log in", file: "/demo", isOn: true, memory: memory(1.4)),
        StartupItem(id: "slack", name: "Slack", bundleID: "com.tinyspeck.slackmacgap", kind: "Starts when you log in", file: "/demo", isOn: true, memory: memory(0.9)),
        StartupItem(id: "spotify", name: "Spotify", bundleID: "com.spotify.client", kind: "Starts when you log in", file: "/demo", isOn: true, memory: memory(0.4)),
        StartupItem(id: "chrome", name: "Google Chrome", bundleID: "com.google.Chrome", kind: "Update checker, runs in the background", file: "/demo", isOn: true, memory: memory(0.06)),
        StartupItem(id: "steam", name: "Steam", bundleID: "com.valvesoftware.steam", kind: "Starts when you log in", file: "/demo", isOn: false),
        StartupItem(id: "zoom", name: "Zoom", bundleID: "us.zoom.xos", kind: "Update checker, runs in the background", file: "/demo", isOn: false),
    ]

    // MARK: Memory

    private static let charted: [(id: String, name: String, gb: Double, processor: Double, processes: Int32)] = [
        ("com.google.Chrome", "Google Chrome", 4.2, 9, 31), ("com.apple.dt.Xcode", "Xcode", 2.6, 4.2, 9), ("com.docker.docker", "Docker", 1.4, 2.1, 6),
        ("com.tinyspeck.slackmacgap", "Slack", 0.9, 1.3, 7), ("com.figma.Desktop", "Figma", 0.7, 0.8, 5), ("com.spotify.client", "Spotify", 0.4, 0.6, 4),
    ]

    static let running = charted.map { RunningApp(id: $0.id, name: $0.name, path: nil, memory: memory($0.gb), processor: $0.processor, pids: Array(1...$0.processes)) }
    static let climbs = ["com.google.Chrome": Climb(from: memory(1.9), to: memory(4.2), since: .daysAgo(3.02))]

    /// Up and down with the working day, except for one app that keeps climbing.
    private static func memory(of id: String, hoursAgo h: Double) -> Double {
        let wiggle = sin(h * 0.9) * 0.05 + sin(h * 0.23 + 1) * 0.07
        let workday = max(0, sin((h - 5) / 24 * 2 * .pi)) * 0.35
        let settle = min(1, h / 3), now = charted.first { $0.id == id }?.gb ?? 0.5
        return switch id {
        case "com.google.Chrome": max(0.4, (h < 72 ? 4.2 - 2.3 * (h / 72) : 1.9 - workday * 0.8) + wiggle * settle * 1.6)
        case "com.apple.dt.Xcode": max(0.3, now - workday * 1.4 * settle + wiggle * settle * 1.8)
        case "com.docker.docker": max(0.3, now + wiggle * settle)
        default: max(0.1, now - workday * min(0.8, now) * settle + wiggle * settle * min(0.6, now))
        }
    }

    static func memoryHistory(_ range: MemoryRange, _ ids: [String]) -> [String: [MemoryPoint]] {
        let steps = 120
        return Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, (0...steps).map { step in
                let hoursAgo = range.hours * Double(steps - step) / Double(steps)
                return MemoryPoint(app: id, date: .now.addingTimeInterval(-hoursAgo * 3600), bytes: memory(memory(of: id, hoursAgo: hoursAgo)))
            })
        })
    }

    // MARK: Growth

    /// Used space a number of days ago, with one cleanup eight days back.
    static func used(daysAgo d: Double) -> Double {
        let recent = used - 31.4 / 30 * min(d, 30) + (d > 8 ? 9.4 : 0)
        let earlier = max(0, d - 30) * 0.36
        let wiggle = (sin(d * 0.9) * 0.9 + sin(d * 0.31) * 1.3) * min(1, d / 6)
        return recent - earlier + wiggle
    }

    static var usedHistory: [UsedPoint] { stride(from: 365, through: 0, by: -1).map { UsedPoint(date: .daysAgo(Double($0)), bytes: bytes(used(daysAgo: Double($0)))) } }

    static func growth(_ range: GrowthRange) -> Growth.Changes {
        let list: [(area: String, gb: Double)] = switch range {
        case .month: [("xcode", 11.6), ("docker", 7.4), ("photos", 4.9), ("messages", 1.3), ("downloads", -3.2)]
        case .quarter: [("xcode", 19.8), ("docker", 12.2), ("photos", 10.1), ("models", 8.2), ("messages", 2.1), ("downloads", -8.8)]
        case .year: [("photos", 48.3), ("xcode", 33.5), ("models", 22.8), ("library", 22.6), ("docker", 15.7), ("downloads", -0.3)]
        }
        return Growth.Changes(source: .record(days: range.rawValue), list: list.compactMap { one in
            Area.named(one.area).map { Grower(id: $0.id, name: $0.name, symbol: $0.symbol, hue: $0.hue, bytes: bytes(one.gb)) }
        })
    }

    // MARK: Large files and history

    static let files: [BigFile] = [
        ("Lisbon trip raw.mov", .video, 8.9, 421, "Downloads"), ("Ubuntu ARM.utm", .machine, 7.4, 308, "Documents/Projects"), ("Client archive 2023.zip", .archive, 4.7, 764, "Downloads"),
        ("Screen Recording 14 March.mov", .video, 3.2, 291, "Movies"), ("Xcode_26.4.xip", .installer, 3.1, 243, "Downloads"), ("Wedding final v2.mp4", .video, 2.8, 512, "Movies"),
        ("Podcast master ep12.wav", .audio, 2.2, 380, "Documents/Client work"), ("ubuntu-24.04-arm64.iso", .diskImage, 1.9, 310, "Downloads"), ("Keynote export.mov", .video, 1.6, 97, "Documents/Client work"),
        ("Training data.parquet", .data, 1.4, 22, "Documents/Projects"), ("Voice memos backup.zip", .archive, 1.2, 655, "Documents"), ("Drone over harbour.mp4", .video, 1.1, 44, "Movies"),
    ].map { (file: (String, FileKind, Double, Double, String)) in
        BigFile(id: "/demo/\(file.0)", name: file.0, kind: file.1, bytes: bytes(file.2), frees: bytes(file.2), last: .daysAgo(file.3), isOpenedDateKnown: true, folder: file.4)
    }

    private static func record(_ days: Double, _ title: String, _ gb: Double, _ items: Int, _ parts: [String], _ state: CleanupRecord.State) -> CleanupRecord {
        CleanupRecord(date: .daysAgo(days), freed: state == .freed ? .daysAgo(days) : nil, title: title, estimated: bytes(gb), bytes: bytes(gb), itemCount: items, parts: parts, state: state)
    }

    static let records = [
        record(3, "Browser and app caches", 4.2, 2_318, ["App caches 3.4 GB", "logs 800 MB"], .waiting(until: .inDays(4))),
        record(8, "Old installers and leftovers", 9.4, 412, ["Old installers 5.6 GB", "leftovers from deleted apps 3.8 GB"], .freed),
        record(24, "iOS 26.4 simulator", 7.8, 1, ["Couldn't go to the Trash, so LowTide asked first"], .freed),
        record(37, "Duplicate videos", 6.1, 9, ["Duplicates 6.1 GB"], .putBack),
        record(58, "Docker images", 12.6, 14, ["Unused images 12.6 GB"], .freed),
    ]

    static let neverTouch = [("~/Documents/Taxes", 0.4), ("~/Pictures/Family", 18.2), ("~/Projects/lowtide", 0.3)].map { ProtectedFolder(path: $0.0, bytes: bytes($0.1)) }

    // MARK: Now

    static var readings: Readings {
        var now = Readings()
        now.memoryTotal = 17_179_869_184
        now.memoryUsed = memory(12.1)
        now.processor = 18
        now.cores = 10
        now.graphics = 9
        now.temperature = 47
        now.battery = .init(percent: 78, isCharging: false, isPluggedIn: false, minutes: nil, health: 97, cycles: 212)
        now.download = 2_400_000
        now.upload = 300_000
        return now
    }

    /// A smooth, made-up reading that ends near `middle`.
    static func wave(_ middle: Double, _ spread: Double) -> [Double] {
        (0..<36).map { step in
            let t = Double(step)
            return max(0, middle + spread * (sin(t * 0.7) * 0.6 + sin(t * 0.29 + middle) * 0.5) * min(1, (36 - t) / 6))
        }
    }
}

extension AppStore {
    /// Plays a cleanup with sample data. Nothing is removed, because nothing is there.
    func actOut(_ plan: CleanupPlan, keep: Bool, _ progress: @MainActor @Sendable (Double) -> Void) async -> [CleanupRecord] {
        for step in 1...16 {
            try? await Task.sleep(for: .milliseconds(80))
            progress(Double(step) / 16)
        }
        var record = CleanupRecord(title: CleanupPlan.title(plan.groups), estimated: plan.bytes, bytes: plan.bytes, itemCount: plan.groups.count, parts: plan.groups.map { "\($0.name) \($0.bytes.sizeText)" }, state: .waiting(until: .inDays(Cleaner.daysToKeep)))
        records.insert(record, at: 0)
        if !keep {
            mark([record.id], .freed)
            record = records[0]
        }
        return [record]
    }

    /// Changes a line in History, and the free space that goes with it.
    func mark(_ ids: Set<CleanupRecord.ID>, _ state: CleanupRecord.State) {
        withAnimation(Motion.tide) {
            for index in records.indices where ids.contains(records[index].id) {
                records[index].state = state
                guard state == .freed else { continue }
                records[index].freed = .now
                space.available += records[index].bytes
                space.free += records[index].bytes
            }
        }
    }

    /// LowTide with sample data. It can't scan, clean or quit anything, because it has no caretaker.
    static func demo() -> AppStore {
        let store = AppStore(caretaker: nil)
        store.space = Demo.space
        store.scan = .done
        store.lastChecked = .now.addingTimeInterval(-2.2 * 3600)
        store.everyday = Demo.everyday
        store.developer = Demo.developer
        store.files = Demo.files
        store.disk = Demo.disk
        store.records = Demo.records
        store.neverTouch = Demo.neverTouch
        store.usedHistory = Demo.usedHistory
        store.growth = Dictionary(uniqueKeysWithValues: GrowthRange.allCases.map { ($0, Demo.growth($0)) })
        store.apps = Demo.apps
        store.startup = Demo.startup
        store.updates = Dictionary(uniqueKeysWithValues: Demo.updates.map { ($0.appID, $0) })
        store.updateCheck = .done(.now.addingTimeInterval(-3600), 0)
        store.now = Demo.readings
        store.processor = Demo.wave(18, 7)
        store.graphics = Demo.wave(9, 4)
        store.temperature = Demo.wave(47, 1.6)
        store.download = Demo.wave(2.4, 1.7)
        store.running = Demo.running
        store.openApps = Dictionary(uniqueKeysWithValues: Demo.running.map { ($0.id, Date.daysAgo(3)) })
        store.climbs = Demo.climbs
        store.security = SecurityCheck(parts: [.fileVault: true, .gatekeeper: true, .xProtect: true, .firewall: false])
        return store
    }
}
