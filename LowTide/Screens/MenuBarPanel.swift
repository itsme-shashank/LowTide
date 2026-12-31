import SwiftUI

/// The small live panel behind the menu bar icon.
struct MenuBarPanel: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @AppStorage(BeachTheme.key) private var hasBeach = true

    var body: some View {
        // White words need water behind them, so an emptier disk gets darker ones above it.
        let level = (store.used - store.waiting) / store.capacity, isFull = level >= 0.6
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: isFull ? .bottomLeading : .topLeading) {
                TideWater(level: level, waitingLevel: store.used / store.capacity, waveHeight: 2.2, waveLength: 190, beach: SeaBeach(coconut: 0.82))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(sizeText(store.free)) free").font(.system(size: 26, weight: .bold, design: .rounded)).tracking(-0.4)
                    Text(line).font(.callout).opacity(0.85)
                }
                .foregroundStyle(isFull ? .white : .primary)
                .padding(14)
            }
            .frame(height: 118)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(store.running.filter { store.climbs[$0.id] != nil }.prefix(2)) { alert($0) }
                if store.space.available < store.space.capacity / 12 { lowSpace }
                VStack(spacing: 10) {
                    reading("Memory", "\(store.now.memoryUsed.memoryText) of \(store.now.memoryTotal.memoryText)", store.now.memoryShare, .violet)
                    reading("Processor", "\(Int(store.now.processor.rounded()))%", store.now.processor / 100, .ocean)
                    if let battery = store.now.battery { reading("Battery", "\(battery.percent)%", Double(battery.percent) / 100, .kelp) } else { reading("Graphics", "\(Int(store.now.graphics ?? 0))%", (store.now.graphics ?? 0) / 100, .rose) }
                }
                HStack {
                    if let temperature = store.now.temperature {
                        Label(Measurement(value: temperature, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))), systemImage: "thermometer.medium")
                        Spacer()
                    }
                    Label(speedText(store.now.download), systemImage: "arrow.down")
                    Spacer()
                    Label(speedText(store.now.upload), systemImage: "arrow.up")
                }
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()

                Rectangle().fill(Tide.hairline).frame(height: 1)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Using the most memory").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(store.running.prefix(3)) { app in
                        HStack(spacing: 9) {
                            AppIcon(id: app.id, path: app.path, size: 22)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            Text(app.memory.memoryText).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button { open() } label: { Text("Open LowTide").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Menu {
                        SettingsLink { Text("Settings…") }
                        Button("Quit LowTide") { NSApp.terminate(nil) }
                    } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .controlSize(.large)
            }
            .padding(14)
        }
        .frame(width: 320)
        .tint(Hue.ocean.action)
        .environment(\.hasBeach, hasBeach)
        .task { await store.watch(apps: true) }
    }

    private var line: String {
        if store.isAlmostFull { return "Your disk is \(store.space.isFull ? "full" : "almost full")" }
        if let full = store.fullDate { return "Full around \(full.comingDay)" }
        return "\(sizeText(store.used)) of \(sizeText(store.capacity)) used"
    }

    private func open(_ screen: Screen? = nil) {
        if let screen { store.screen = screen }
        openWindow(id: "main")
        NSApp.activate()
    }

    private func reading(_ title: String, _ value: String, _ fraction: Double, _ hue: Hue) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            MeterBar(value: fraction, color: hue.action)
        }
        .accessibilityElement(children: .combine)
    }

    private func alert(_ app: RunningApp) -> some View {
        warning("\(app.name) keeps climbing", "\(store.climbs[app.id]?.from.memoryText ?? "") at first, \(app.memory.memoryText) now", "Quit") { Task { await store.quit(app) } }
    }

    private var lowSpace: some View {
        warning("Your disk is nearly full", "\(sizeText(store.ticked(.everything))) can go safely", "Clean up") { open(.overview) }
    }

    private func warning(_ title: String, _ detail: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(title).font(.callout.weight(.semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tide.warning)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 6)
                Button(button, action: action).controlSize(.small)
            }
        }
        .padding(11)
        .background(Tide.warning.opacity(0.12), in: .rect(cornerRadius: 10, style: .continuous))
    }
}
