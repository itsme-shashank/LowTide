import Foundation

/// Something that starts by itself after you log in.
nonisolated struct StartupItem: Identifiable, Sendable, Equatable {
    /// The name macOS knows it by.
    let id: String
    let name: String
    let bundleID: String?
    /// "Update checker, runs in the background"
    let kind: String
    /// The file that describes it. Nil for items that only System Settings can change.
    let file: String?
    var isOn: Bool
    var memory: Int64 = 0
}

/// Lists and switches background items with macOS's own launchctl. Nothing is deleted, so a switch can always go back.
nonisolated enum StartupItems {
    static func read(_ mac: Mac, user: uid_t = getuid(), memory: (Int32) -> Int64 = { _ in 0 }) -> [StartupItem] {
        let switches = switches(mac.tools, user), running = running(mac.tools)
        var items: [StartupItem] = []
        for folder in ["~/Library/LaunchAgents", "/Library/LaunchAgents"] {
            for name in FileManager.default.names(in: mac.places.real(folder)).sorted() where name.hasSuffix(".plist") {
                let path = mac.places.expand(folder + "/" + name)
                guard let data = FileManager.default.contents(atPath: mac.places.real(path)), let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let label = info["Label"] as? String, !label.hasPrefix("com.apple."), startsByItself(info) else { continue }
                let program = info["Program"] as? String ?? (info["ProgramArguments"] as? [String])?.first ?? ""
                let app = owner(label, program, mac)
                items.append(StartupItem(
                    id: label, name: app?.name ?? Everyday.friendlyName(label), bundleID: app?.id, kind: kind(label, program, info), file: path,
                    isOn: !(switches[label] == false) && !(info["Disabled"] as? Bool ?? false && switches[label] == nil), memory: running[label].map(memory) ?? 0
                ))
            }
        }
        // Helpers that apps registered themselves. macOS wants these changed in System Settings.
        for (label, isOn) in switches.sorted(by: { $0.key < $1.key }) where !label.hasPrefix("com.apple.") && !items.contains(where: { $0.id == label }) {
            let plain = label.replacing(/^[A-Z0-9]{10}\./, with: "")
            guard let app = mac.apps.owner(ofFolder: plain), plain != app.id else { continue }
            // "com.example.app.HealthMonitor" is the app's HealthMonitor helper.
            let part = plain.lowercased().hasPrefix(app.id.lowercased() + ".") ? String(plain.dropFirst(app.id.count + 1)) + " helper" : "Helper"
            items.append(StartupItem(id: label, name: app.name, bundleID: app.id, kind: "\(part.prefix(1).uppercased() + part.dropFirst()), runs in the background", file: nil, isOn: isOn, memory: running[label].map(memory) ?? 0))
        }
        return items.sorted { ($0.isOn ? 0 : 1, -$0.memory, $0.name) < ($1.isOn ? 0 : 1, -$1.memory, $1.name) }
    }

    /// Turns an item on or off, now and after the next restart. Returns whether macOS agreed.
    static func set(_ item: StartupItem, on: Bool, _ mac: Mac, user: uid_t = getuid()) -> Bool {
        guard let file = item.file, let tool = mac.tools.find("launchctl") ?? ["/bin/launchctl"].first else { return false }
        let domain = "gui/\(user)", run = { (arguments: [String]) in mac.tools.run(Command(tool: tool, arguments: arguments), 10)?.isFine ?? false }
        guard run([on ? "enable" : "disable", "\(domain)/\(item.id)"]) else { return false }
        // Starting or stopping it now may fail when it already is, and that's fine.
        _ = on ? run(["bootstrap", domain, mac.places.real(file)]) : run(["bootout", "\(domain)/\(item.id)"])
        return true
    }

    private static func startsByItself(_ info: [String: Any]) -> Bool {
        info["RunAtLoad"] as? Bool == true || info["KeepAlive"] as? Bool == true || info["KeepAlive"] is [String: Any] || info["StartInterval"] != nil || info["StartCalendarInterval"] != nil || info["WatchPaths"] != nil
    }

    private static func owner(_ label: String, _ program: String, _ mac: Mac) -> AppBundle? {
        if let bundle = ProcessMonitor.bundlePath(program), let app = mac.apps.apps.first(where: { bundle.hasPrefix($0.path) }) { return app }
        if label.lowercased().contains("google"), label.lowercased().contains("keystone") || label.lowercased().contains("update") { return mac.apps.app("com.google.Chrome") }
        return mac.apps.owner(ofFolder: label)
    }

    private static func kind(_ label: String, _ program: String, _ info: [String: Any]) -> String {
        let text = (label + program).lowercased()
        if text.contains("update") || text.contains("keystone") { return "Update checker, runs in the background" }
        if info["KeepAlive"] as? Bool == true || info["KeepAlive"] is [String: Any] { return "Starts when you log in and keeps running" }
        if info["StartInterval"] != nil || info["StartCalendarInterval"] != nil { return "Runs now and then in the background" }
        return "Starts when you log in"
    }

    /// The items someone switched on or off: "com.example.agent" => disabled
    static func switches(_ tools: Tools, _ user: uid_t) -> [String: Bool] {
        let text = tools.run(Command(tool: "/bin/launchctl", arguments: ["print-disabled", "gui/\(user)"]), 10)?.output ?? ""
        return Dictionary(text.matches(of: /"([^"]+)" => (enabled|disabled|true|false)/).map { (String($0.1), $0.2 == "enabled" || $0.2 == "false") }) { $1 }
    }

    /// The process number of every item that's running.
    private static func running(_ tools: Tools) -> [String: Int32] {
        let text = tools.run(Command(tool: "/bin/launchctl", arguments: ["list"]), 10)?.output ?? ""
        return Dictionary(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            return parts.count == 3 ? Int32(parts[0]).map { (String(parts[2]), $0) } : nil
        }) { $1 }
    }
}
