import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("showsInMenuBar") private var showsInMenuBar = true
    @AppStorage("checksForUpdates") private var checksForUpdates = false
    @AppStorage(BeachTheme.key) private var hasBeach = true
    @State private var opensAtLogin = ThisMac.opensAtLogin
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { opensAtLogin }, set: change)) {
                    Text("Open at login")
                    Text(problem ?? "LowTide starts quietly in the menu bar, so its record of memory and disk space has no gaps.")
                }
                Toggle(isOn: $showsInMenuBar) {
                    Text("Show in the menu bar")
                    Text("The small panel with live readings and warnings.")
                }
                Toggle(isOn: $hasBeach) {
                    Text("Beach theme")
                    Text("Sand, a palm, shells and a small crab. The more space is free, the more beach you see.")
                }
            }
            Section {
                Toggle(isOn: $checksForUpdates) {
                    Text("Look for app updates once a day")
                    Text("The only thing LowTide goes online for. It asks Apple about App Store apps, and the update address of each other app.")
                }
            }
            Section {
                LabeledContent {
                    if store.hasFullAccess {
                        StatusTag(text: "On", symbol: "checkmark.circle.fill", color: Tide.good)
                    } else {
                        Button("Open System Settings") { ThisMac.openAccessSettings() }
                    }
                } label: {
                    Text("Full Disk Access")
                    Text("Lets LowTide measure Mail, Messages, Photos and data inside other apps.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func change(_ isOn: Bool) {
        problem = ThisMac.openAtLogin(isOn)
        opensAtLogin = ThisMac.opensAtLogin
    }
}
