import Foundation

/// A newer version of an installed app, and how to get it.
nonisolated struct AppUpdate: Sendable, Equatable {
    enum Way: Sendable, Equatable {
        /// Its page in the App Store.
        case appStore(URL)
        /// Homebrew installs it.
        case homebrew(String)
        /// The app updates itself when it's opened.
        case inApp
        /// Its own website.
        case website(URL)
    }

    let appID: String
    let version: String
    let way: Way
}

/// Looks for newer versions of installed apps. This is the only thing LowTide goes online for.
///
/// It asks Apple about App Store apps, and asks each app's own update address. For the rest it downloads
/// Homebrew's public list of all apps and compares it here, so nobody learns which apps you have.
nonisolated struct UpdateFinder: Sendable {
    var fetch: @Sendable (URL) async throws -> Data = UpdateFinder.download
    var country = Locale.current.region?.identifier ?? "US"

    static let caskList = URL(string: "https://formulae.brew.sh/api/cask.json")!

    /// Returns what it found, and how many places didn't answer.
    @concurrent func find(_ apps: [AppBundle]) async -> (updates: [AppUpdate], failures: Int) {
        let store = apps.filter { $0.source == .appStore }, own = apps.filter { $0.source != .appStore && $0.feed != nil }
        async let fromStore = storeUpdates(store)
        async let fromFeeds = feedUpdates(own)
        async let casks = try? fetch(Self.caskList)
        var (updates, failures) = await fromStore
        let feeds = await fromFeeds
        updates += feeds.updates

        // Apps without an address of their own, or whose address didn't answer.
        let rest = apps.filter { app in app.source != .appStore && !feeds.answered.contains(app.id) }
        if let list = await casks {
            updates += Self.caskUpdates(rest, list)
        } else if !rest.isEmpty {
            failures += 1
        }
        return (updates.sorted { $0.appID < $1.appID }, failures)
    }

    static func download(_ url: URL) async throws -> Data {
        // Nothing that identifies this Mac: no cookies, no stored data, and a plain name.
        let settings = URLSessionConfiguration.ephemeral
        settings.httpAdditionalHeaders = ["User-Agent": "LowTide"]
        settings.timeoutIntervalForRequest = 20
        settings.httpShouldSetCookies = false
        let (data, answer) = try await URLSession(configuration: settings).data(from: url)
        guard let answer = answer as? HTTPURLResponse, answer.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    // MARK: App Store

    private func storeUpdates(_ apps: [AppBundle]) async -> (updates: [AppUpdate], failures: Int) {
        var updates: [AppUpdate] = [], failures = 0
        for start in stride(from: 0, to: apps.count, by: 50) {
            let part = Array(apps[start..<min(apps.count, start + 50)])
            var address = URLComponents(string: "https://itunes.apple.com/lookup")!
            address.queryItems = [.init(name: "bundleId", value: part.map(\.id).joined(separator: ",")), .init(name: "entity", value: "macSoftware"), .init(name: "country", value: country)]
            guard let url = address.url, let data = try? await fetch(url) else { failures += 1; continue }
            updates += Self.storeUpdates(part, data)
        }
        return (updates, failures)
    }

    static func storeUpdates(_ apps: [AppBundle], _ data: Data) -> [AppUpdate] {
        struct Answer: Decodable { struct App: Decodable { var bundleId: String?; var version: String?; var trackId: Int? }; var results: [App] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        return answer.results.compactMap { found in
            guard let app = apps.first(where: { $0.id == found.bundleId }), let version = found.version, let number = found.trackId,
                  isNewer(version, than: app.version), let page = URL(string: "macappstore://apps.apple.com/app/id\(number)") else { return nil }
            return AppUpdate(appID: app.id, version: version, way: .appStore(page))
        }
    }

    // MARK: The app's own address

    private func feedUpdates(_ apps: [AppBundle]) async -> (updates: [AppUpdate], answered: Set<String>) {
        await withTaskGroup(of: (String, AppUpdate?, Bool).self) { group in
            for app in apps {
                guard let feed = app.feed, feed.scheme == "https" else { continue }
                group.addTask {
                    guard let data = try? await fetch(feed), let version = Appcast.newest(in: data) else { return (app.id, nil, false) }
                    let update = Self.isNewer(version, than: app.version) ? AppUpdate(appID: app.id, version: version, way: .inApp) : nil
                    return (app.id, update, true)
                }
            }
            var updates: [AppUpdate] = [], answered = Set<String>()
            for await (id, update, didAnswer) in group {
                if let update { updates.append(update) }
                if didAnswer { answered.insert(id) }
            }
            return (updates, answered)
        }
    }

    // MARK: Homebrew's list

    static func caskUpdates(_ apps: [AppBundle], _ data: Data) -> [AppUpdate] {
        guard let casks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var byApp: [String: [String: Any]] = [:]
        for cask in casks {
            guard cask["deprecated"] as? Bool != true, cask["disabled"] as? Bool != true, let token = cask["token"] as? String, !token.contains("@") else { continue }
            for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
                // The first one with a name wins, unless a later one has exactly the app's name as its token.
                for name in (artifact["app"] as? [Any] ?? []).compactMap({ $0 as? String }) {
                    let key = name.lastPathName.lowercased()
                    if byApp[key] == nil || token == key.replacingOccurrences(of: ".app", with: "").replacingOccurrences(of: " ", with: "-") { byApp[key] = cask }
                }
            }
        }
        return apps.compactMap { app in
            guard let cask = byApp[app.path.lastPathName.lowercased()], mentions(app.id, cask), let full = cask["version"] as? String, let token = cask["token"] as? String, full != "latest" else { return nil }
            let version = String(full.prefix { $0 != "," })
            guard isNewer(version, than: app.version) else { return nil }
            if app.source == .homebrew { return AppUpdate(appID: app.id, version: version, way: .homebrew(token)) }
            if cask["auto_updates"] as? Bool == true { return AppUpdate(appID: app.id, version: version, way: .inApp) }
            guard let page = (cask["homepage"] as? String).flatMap(URL.init(string:)) else { return nil }
            return AppUpdate(appID: app.id, version: version, way: .website(page))
        }
    }

    /// Two apps can share a name. The list usually names the app's ID too, in its notes on removing the app.
    private static func mentions(_ id: String, _ cask: [String: Any]) -> Bool {
        let artifacts = (cask["artifacts"] as? [[String: Any]] ?? []).filter { $0["zap"] != nil || $0["uninstall"] != nil }
        guard !artifacts.isEmpty, let text = try? JSONSerialization.data(withJSONObject: artifacts) else { return false }
        return String(decoding: text, as: UTF8.self).lowercased().contains(id.lowercased())
    }

    // MARK: Versions

    /// Compares versions number by number. When one is only longer than the other, they count as the same,
    /// because makers often leave out the last part.
    static func isNewer(_ new: String, than old: String) -> Bool {
        func numbers(_ text: String) -> [Int] { text.split { !$0.isNumber }.compactMap { Int($0) } }
        let a = numbers(new), b = numbers(old)
        guard !a.isEmpty, !b.isEmpty else { return false }
        for (x, y) in zip(a, b) where x != y { return x > y }
        // "2.1" to "2.1.3" is an update. "2.1" to "2.1.0.4821" is the same version with a build number.
        return a.count == b.count + 1 && a.count <= 3 && a[a.count - 1] > 0 && a[a.count - 1] < 1000
    }
}

/// Reads the update list format most Mac apps use.
nonisolated private final class Appcast: NSObject, XMLParserDelegate {
    private var versions: [String] = [], current: String?, text = "", isSkipped = false

    static func newest(in data: Data) -> String? {
        let reader = Appcast(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        return reader.versions.reduce(nil) { best, next in best.map { UpdateFinder.isNewer(next, than: $0) ? next : $0 } ?? next }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        if name == "item" { current = nil; isSkipped = false }
        if name == "enclosure" {
            if let system = attributes["sparkle:os"], system != "macos" { isSkipped = true }
            current = attributes["sparkle:shortVersionString"] ?? current ?? attributes["sparkle:version"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "sparkle:shortVersionString": current = value
        case "sparkle:version": current = current ?? value
        // Test versions are only for people who asked for them.
        case "sparkle:channel": isSkipped = true
        case "sparkle:minimumSystemVersion":
            let system = ProcessInfo.processInfo.operatingSystemVersion
            if UpdateFinder.isNewer(value, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") { isSkipped = true }
        case "item": if let current, !isSkipped { versions.append(current) }
        default: break
        }
    }
}
