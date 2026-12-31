import SwiftUI

@main
struct LowTideApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage("showsInMenuBar") private var showsInMenuBar = true
    @AppStorage(BeachTheme.key) private var hasBeach = true
    private let store = AppStore.shared

    var body: some Scene {
        Window("LowTide", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 1060, minHeight: 700)
        }
        .defaultSize(width: 1220, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Scan This Mac") { store.startScan() }
                    .keyboardShortcut("r")
                    .disabled(store.isScanning || store.isBusy)
            }
            CommandGroup(after: .sidebar) {
                Toggle("Beach Theme", isOn: $hasBeach)
            }
            CommandMenu("Go") {
                ForEach(Array(Screen.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.title) { store.screen = screen }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }

        MenuBarExtra("LowTide", systemImage: "water.waves", isInserted: $showsInMenuBar) {
            MenuBarPanel()
                .environment(store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

extension AppStore {
    /// `open LowTide.app --args -demo YES` shows sample data and leaves this Mac alone.
    static let shared: AppStore = {
        if UserDefaults.standard.bool(forKey: "demo") { return .demo() }
        return AppStore(caretaker: ThisMac.caretaker())
    }()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await AppStore.shared.begin() }
        // After a login, LowTide starts quietly in the menu bar.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == kAEOpenApplication, event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            for window in NSApp.windows where window.styleMask.contains(.titled) { window.close() }
        }
    }

    /// The records need LowTide to stay open, so closing the window doesn't quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A cleanup is never cut off halfway.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppStore.shared.isBusy else { return .terminateNow }
        Task {
            while AppStore.shared.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
