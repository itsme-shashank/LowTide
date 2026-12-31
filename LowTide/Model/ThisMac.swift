import AppKit
import ServiceManagement

/// Connects the engine to the Mac it runs on.
enum ThisMac {
    static func caretaker() -> Caretaker {
        var around = Caretaker.Surroundings()
        around.isOpen = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        around.isRegistered = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        return Caretaker(around)
    }

    // MARK: Other apps

    /// Apps someone can quit, by bundle ID, with the time they were opened. LowTide itself isn't in here,
    /// and neither are the parts of macOS that run in the background: quitting one of those can log you out.
    static func openApps() -> [String: Date?] {
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard app != .current, let id = app.bundleIdentifier, id != "com.apple.finder" else { return false }
            return app.activationPolicy == .regular || app.activationPolicy == .accessory && !id.hasPrefix("com.apple.")
        }
        return Dictionary(apps.compactMap { app in app.bundleIdentifier.map { ($0, app.launchDate) } }) { first, _ in first }
    }

    static func isOpen(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }

    /// Asks an app to quit, the same way as choosing Quit in its menu, and waits a few seconds for it.
    static func quit(_ id: String) async -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        for app in apps { app.terminate() }
        for _ in 0..<40 where isOpen(id) { try? await Task.sleep(for: .milliseconds(200)) }
        return !isOpen(id)
    }

    // MARK: Finder and System Settings

    static func showInFinder(_ paths: [String]) {
        let places = Places.thisMac
        let there = paths.map(places.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        if !there.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(there) }
    }

    static func open(_ url: URL) { NSWorkspace.shared.open(url) }

    static func openAccessSettings() { settings("com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") }
    static func openPhotosSettings() { settings("com.apple.settings.PrivacySecurity.extension?Privacy_Photos") }
    static func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    private static func settings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:" + page) { open(url) }
    }

    /// Lets someone pick folders. Returns them the short way: "~/Documents/Taxes".
    static func chooseFolders() -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Protect"
        panel.message = "LowTide will never touch these folders or anything in them."
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.map { Places.thisMac.short($0.path) }
    }

    // MARK: LowTide itself

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns what macOS said when it didn't work.
    static func openAtLogin(_ isOn: Bool) -> String? {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch { return error.localizedDescription }
    }

    /// True while a window of LowTide or its menu bar panel can be seen. The icon in the menu bar is a window too,
    /// but a very low one.
    static var isOnScreen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) && $0.frame.height > 60 }
    }
}
