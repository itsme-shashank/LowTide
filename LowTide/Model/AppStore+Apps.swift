import SwiftUI

enum UpdateCheck: Equatable {
    /// LowTide only goes online after someone asked it to look for updates once.
    case never
    case checking
    /// When, and how many places didn't answer.
    case done(Date, Int)
}

extension AppStore {
    // MARK: Uninstalling

    /// Removes an app and what it stored. Quits it first when it's open, because its files are in use then.
    func uninstall(_ app: InstalledApp, keepsData: Bool = false) async {
        await change(app) { await $0.uninstall(app, keepsData: keepsData) }
    }

    /// Clears an app's caches, and its settings and data too when `everything` is true. Keeps the app.
    func clear(_ app: InstalledApp, everything: Bool) async {
        await change(app) { await $0.clear(app, everything: everything) }
    }

    private func change(_ app: InstalledApp, _ work: (Caretaker) async -> CleanupRecord?) async {
        guard !isBusy, let caretaker = helper() else { return }
        isBusy = true
        guard await quitFirst(app) else {
            isBusy = false
            notice = Notice(title: "\(app.name) is still open", detail: "It may be asking you something, such as whether to save. Quit it and try again.")
            return
        }
        let record = await work(caretaker), isGone = record?.items.contains { $0.from == app.bundle.path } ?? false
        if isGone { withAnimation(Motion.settle) { apps.removeAll { $0.id == app.id } } }
        records = await caretaker.cleaner.records
        isBusy = false
        refresh()
        if record == nil { notice = Notice(title: "Nothing to remove", detail: "\(app.name) has nothing left to clear.") }
        if let skipped = record?.skipped, !skipped.isEmpty {
            notice = Notice(title: record?.items.isEmpty == true ? "Nothing was moved" : "Some things stayed where they are", detail: reasons(skipped))
        }
    }

    private func quitFirst(_ app: InstalledApp) async -> Bool { ThisMac.isOpen(app.id) ? await ThisMac.quit(app.id) : true }

    // MARK: Updates

    var updatable: [InstalledApp] { apps.filter { updates[$0.id] != nil } }

    func checkForUpdates() async {
        guard updateCheck != .checking, !apps.isEmpty, helper() != nil else { return }
        updateCheck = .checking
        let (found, failures) = await UpdateFinder().find(apps.map(\.bundle))
        updates = Dictionary(found.map { ($0.appID, $0) }) { first, _ in first }
        updateCheck = .done(.now, failures)
        defaults.set(true, forKey: "checksForUpdates")
        defaults.set(Date.now, forKey: "checkedForUpdates")
    }

    func update(_ app: InstalledApp) async {
        guard let caretaker = helper(), let update = updates[app.id] else { return }
        switch update.way {
        case .appStore(let page), .website(let page): ThisMac.open(page)
        case .inApp: ThisMac.open(Places.thisMac.url(app.bundle.path))
        case .homebrew(let name):
            guard updating == nil, let brew = caretaker.around.tools.find("brew") else { return }
            updating = app.id
            let tools = caretaker.around.tools
            let answer = await Self.away { tools.run(Command(tool: brew, arguments: ["upgrade", "--cask", name]), 1200) }
            updating = nil
            if answer?.isFine == true {
                withAnimation(Motion.settle) { updates[app.id] = nil }
                refresh()
            } else {
                notice = Notice(title: "Homebrew couldn't update \(app.name)", detail: "Run this in Terminal to see why:\nbrew upgrade --cask \(name)")
            }
        }
    }

    // MARK: Startup items

    func loadStartup() async {
        guard let caretaker else { return }
        let around = caretaker.around, bundles = apps.map(\.bundle)
        startup = await Self.away {
            let mac = Mac(places: around.places, tree: .empty, apps: bundles.isEmpty ? around.readApps() : AppCatalog(apps: bundles), tools: around.tools)
            return StartupItems.read(mac, memory: ProcessMonitor.memory)
        }
    }

    func setStartup(_ item: StartupItem, on: Bool) async {
        guard let caretaker = helper(), let index = startup.firstIndex(where: { $0.id == item.id }) else { return }
        guard item.file != nil else { return ThisMac.openLoginItems() }
        startup[index].isOn = on
        let mac = Mac(places: caretaker.around.places, tree: .empty, apps: AppCatalog(apps: []), tools: caretaker.around.tools)
        let worked = await Self.away { StartupItems.set(item, on: on, mac) }
        if !worked { notice = Notice(title: "macOS didn't allow the change", detail: "Open Login Items in System Settings to turn \(item.name) \(on ? "on" : "off").") }
        await loadStartup()
    }
}
