import AppKit
import SwiftUI

extension AppStore {
    /// How many readings the small charts show.
    static let kept = 36

    // MARK: Live readings

    /// Keeps the readings fresh until the calling view goes away. Every screen shares one clock.
    /// - Parameter apps: also reads what every app uses.
    func watch(apps: Bool = false) async {
        guard let caretaker else { return }
        let id = UUID()
        watchers[id] = apps
        if tasks["live"] == nil {
            tasks["live"] = Task {
                while !watchers.isEmpty {
                    await readIfSeen(caretaker)
                    try? await Task.sleep(for: beat, tolerance: beat / 10)
                }
                tasks["live"] = nil
            }
        }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        watchers[id] = nil
    }

    /// Reads everything again, unless nobody can see it or it was read a moment ago.
    private func readIfSeen(_ caretaker: Caretaker) async {
        guard !watchers.isEmpty, isSeen(), lastLive.map({ $0.duration(to: .now) > beat * 0.45 }) ?? true else { return }
        lastLive = .now
        await read(caretaker, apps: watchers.values.contains(true))
    }

    private func read(_ caretaker: Caretaker, apps: Bool) async {
        let (now, running) = await Self.away { (caretaker.system.read(), apps ? caretaker.processes.read() : nil) }
        self.now = now
        func add(_ value: Double, to list: inout [Double]) { list = Array((list + [value]).suffix(Self.kept)) }
        add(now.processor, to: &processor)
        if let value = now.graphics { add(value, to: &graphics) }
        if let value = now.temperature { add(value, to: &temperature) }
        add(now.download / 1e6, to: &download)
        guard let running else { return }
        openApps = ThisMac.openApps()
        self.running = running
    }

    func canQuit(_ app: RunningApp) -> Bool { openApps[app.id] != nil }

    /// What macOS and everything too small to list uses.
    var otherMemory: Int64 { max(0, now.memoryUsed - running.reduce(0) { $0 + $1.memory }) }

    func quit(_ app: RunningApp) async {
        guard helper() != nil else { return }
        if await ThisMac.quit(app.id) {
            withAnimation(Motion.settle) {
                running.removeAll { $0.id == app.id }
                climbs[app.id] = nil
            }
        } else {
            notice = Notice(title: "\(app.name) didn't quit", detail: "It may be asking you something, such as whether to save.")
        }
    }

    // MARK: Memory over time

    /// What some apps used, by bundle ID.
    func memory(_ range: MemoryRange, of apps: [String]) async -> [String: [MemoryPoint]] {
        guard let caretaker else { return Demo.memoryHistory(range, apps) }
        if apps.isEmpty { return [:] }
        return await Self.away { caretaker.journal.memory(since: .now.addingTimeInterval(-range.hours * 3600), step: range.step, only: apps) }
    }

    // MARK: Records

    /// Notes the memory of every app once a minute and the disk once an hour. This is what the charts are made of.
    func keepRecords() async {
        guard let caretaker else { return }
        // Its own monitor, so it doesn't disturb the live readings.
        let monitor = ProcessMonitor()
        await Self.away { caretaker.system.learnBatteryHealth() }
        var minute = 0
        while !Task.isCancelled {
            let isHour = minute % 60 == 0, looksForLeaks = minute % 5 == 0, opened = ThisMac.openApps()
            let (running, climbs) = await Self.away {
                let running = monitor.read()
                caretaker.note(running)
                if isHour { caretaker.noteSpace() }
                return (running, looksForLeaks ? caretaker.climbs(running, opened: opened.compactMapValues { $0 }) : nil)
            }
            if let climbs, climbs != self.climbs { self.climbs = climbs }
            if self.running.isEmpty { self.running = running }
            if isHour { await keepTidy() }
            minute += 1
            try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
        }
    }

    private func keepTidy() async {
        guard let caretaker else { return }
        let tidied = await caretaker.cleaner.tidy()
        if tidied != records {
            records = tidied
            if let space = caretaker.around.readSpace() { self.space = space }
        }
        security = await Self.away { SecurityCheck.read(caretaker.around.tools) }
        refreshIfOld()
        if defaults.bool(forKey: "checksForUpdates"), (defaults.object(forKey: "checkedForUpdates") as? Date ?? .distantPast) < .daysAgo(0.95) { await checkForUpdates() }
    }

    // MARK: Changes outside LowTide

    func listenToMacOS() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.activationPolicy == .regular, let id = app?.bundleIdentifier else { return }
                MainActor.assumeIsolated { self.appChanged(id) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.cameBack() }
        }
        // Fresh numbers right when a window or the menu bar panel shows up.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if let caretaker = self.caretaker { Task { await self.readIfSeen(caretaker) } } }
        }
    }

    /// Things are locked while their app is open, so the lists change when it opens or closes.
    private func appChanged(_ id: String) {
        if apps.contains(where: { $0.id == id }) || id == "com.apple.dt.Xcode" || id == "com.apple.mail" { lookAgain() }
    }

    /// Someone may have changed something in System Settings.
    private func cameBack() {
        guard let caretaker else { return }
        let hadAccess = hasFullAccess
        hasFullAccess = caretaker.around.hasFullAccess()
        if hasFullAccess && !hadAccess {
            if case .access = sheet { sheet = nil }
            startScan()
        }
        if let space = caretaker.around.readSpace(), space != self.space { self.space = space }
        Task { security = await Self.away { SecurityCheck.read(caretaker.around.tools) } }
    }
}
