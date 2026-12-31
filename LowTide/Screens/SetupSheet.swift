import SwiftUI

/// Explains Full Disk Access in plain words, and lets people carry on without it.
struct SetupSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("LowTide can't see everything yet").font(.title2.bold())
                Text("macOS hides some folders until you allow an app to look. LowTide does all its work here, and your files never leave your Mac.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 14) {
                access("Works without it", ["Downloads and Documents", "Applications", "Developer files", "Memory and processor"], "checkmark.circle.fill", Tide.good)
                access("Needs access", ["Mail, Messages and Photos", "Safari data", "Data inside other apps", "The Trash"], "eye.slash.fill", Tide.warning)
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 12) {
                step(1, "Open Full Disk Access in System Settings.")
                step(2, "Turn on LowTide. If it isn't in the list, press + and choose it.")
                step(3, "macOS offers to quit and reopen LowTide. Say yes, and it can scan everything.")
            }
            Text("If you keep limited access, macOS asks about Desktop, Documents and Downloads one by one.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Keep limited access") {
                    dismiss()
                    if !store.hasScanned { store.startScan() }
                }
                Spacer()
                Button("Open System Settings") { ThisMac.openAccessSettings() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(26)
        .frame(width: 560)
        .tint(Hue.ocean.action)
    }

    private func access(_ title: String, _ items: [String], _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).fontWeight(.semibold)
            ForEach(items, id: \.self) { item in
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(color).imageScale(.small)
                    Text(item).font(.callout)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 14)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background { SeaGlass(outline: Circle(), hue: .ocean, shine: 0.6) }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
