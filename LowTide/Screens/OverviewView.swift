import SwiftUI

struct OverviewView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HeroTide().risesIn(0)
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 20) {
                        WorthFixingCard().risesIn(1)
                        GrewCard().risesIn(3)
                    }
                    VStack(spacing: 20) {
                        VitalsGrid().risesIn(2)
                        SecurityCard().risesIn(4)
                    }
                    .frame(width: 360)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .task { await store.watch() }
    }
}

// MARK: - The tide

/// The disk as a tide: water is used space. The dashed line is where the water would drop to.
struct HeroTide: View {
    @Environment(AppStore.self) private var store
    private let height: CGFloat = 310

    var body: some View {
        let surface = store.used - store.waiting
        let ticked = store.ticked(.everything)
        let layout = HeroLayout(level: surface / store.capacity)
        GeometryReader { geo in
            let y = { (gb: Double) in geo.size.height * (1 - gb / store.capacity) }
            let showsLine = store.scan == .done && ticked > 0.05
            // On a very full disk there's no room above the water, so "used" goes below the surface.
            let isUsedInWater = y(store.used) < 42, hasRoomForUsed = !isUsedInWater || !showsLine || y(surface - ticked) - y(store.used) > 38
            ZStack(alignment: .topLeading) {
                TideWater(
                    level: surface / store.capacity, waitingLevel: store.used / store.capacity, bubbles: store.isScanning ? 26 : 0,
                    beach: SeaBeach(ground: .slope, coconut: 0.56, gulls: layout.isHeadlineInWater ? 0...1 : 0.5...1)
                )
                TideGauge(capacity: store.capacity, surface: surface)
                    .padding(.trailing, 18)
                Text("\(sizeText(store.used)) used")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isUsedInWater ? Color.white.opacity(0.92) : .primary.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 64)
                    .offset(y: y(store.used) + (isUsedInWater ? 13 : -30))
                    .opacity(hasRoomForUsed ? 1 : 0)
                if showsLine {
                    LowTideLine(gb: ticked)
                        // Starts beside the words when it would run through them.
                        .padding(.leading, y(surface - ticked) > height - layout.wordsUnderWater(hasNote: store.nextFreeDate != nil) ? min(560, geo.size.width * 0.6) : 28)
                        .padding(.trailing, 64)
                        .offset(y: min(y(surface - ticked), height - 34))
                        .transition(.opacity)
                }
                HeroCopy(layout: layout)
                    .padding(.horizontal, 28)
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .animation(Motion.settle, value: layout)
    }
}

/// Which words are in the water. On a full disk that's all of them, and on an emptier one they move up into the air.
private struct HeroLayout: Equatable {
    let isHeadlineInWater: Bool
    let isNoteInWater: Bool
    let areButtonsInWater: Bool

    init(level: Double) {
        isHeadlineInWater = level >= 0.6
        isNoteInWater = level >= 0.5
        areButtonsInWater = level >= 0.27
    }

    /// How far up from the bottom the words under water reach.
    func wordsUnderWater(hasNote: Bool) -> CGFloat { isHeadlineInWater ? 225 : isNoteInWater && hasNote ? 115 : 80 }
}

private struct TideGauge: View {
    let capacity: Double
    let surface: Double
    @Environment(\.hasBeach) private var hasBeach

    var body: some View {
        // About ten marks, whatever the size of the disk.
        let step = [10.0, 20, 50, 100, 200, 500].first { capacity / $0 <= 11 } ?? 1000
        GeometryReader { geo in
            ForEach(Array(stride(from: step, to: capacity - step * 0.4, by: step)), id: \.self) { gb in
                let isMajor = Int(gb / step) % 2 == 0, isInWater = gb < surface
                // The foam would run through a number that's right on the surface.
                let isInFoam = hasBeach && abs(gb - surface) / capacity * geo.size.height < 9
                HStack(spacing: 6) {
                    if isMajor { Text("\(Int(gb))").font(.caption2.monospacedDigit()).opacity(isInFoam ? 0 : 1) }
                    Rectangle().frame(width: isMajor ? 14 : 8, height: 1)
                }
                .foregroundStyle(isInWater ? Color.white.opacity(hasBeach ? 0.95 : 0.65) : Color.primary.opacity(hasBeach ? 0.6 : 0.4))
                .onBrightWater(isInWater)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: 14)
                .offset(y: geo.size.height * (1 - gb / capacity) - 7)
            }
        }
        .accessibilityHidden(true)
    }
}

private extension View {
    /// Sand makes the water brighter, so white words on it get a soft shadow.
    func onBrightWater(_ isInWater: Bool = true) -> some View { modifier(BrightWater(isInWater: isInWater)) }
}

private struct BrightWater: ViewModifier {
    let isInWater: Bool
    @Environment(\.hasBeach) private var hasBeach
    func body(content: Content) -> some View { content.shadow(color: Tide.waterBottom.opacity(hasBeach && isInWater ? 0.75 : 0), radius: 2.5, y: 0.5) }
}

private struct LowTideLine: View {
    let gb: Double

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            GeometryReader { geo in
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: geo.size.width, y: 0))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            .frame(height: 1.5)
            Text("Low tide: \(sizeText(gb)) lower").font(.callout.weight(.medium))
        }
        .foregroundStyle(.white.opacity(0.92))
        .onBrightWater()
    }
}

private struct HeroCopy: View {
    let layout: HeroLayout
    @Environment(AppStore.self) private var store

    var body: some View {
        // The space sits where the surface is.
        VStack(alignment: .leading, spacing: 0) {
            if layout.isHeadlineInWater { Spacer(minLength: 0) }
            headline.foregroundStyle(layout.isHeadlineInWater ? .white : .primary)
            if layout.isNoteInWater && !layout.isHeadlineInWater { Spacer(minLength: 0) }
            note.foregroundStyle(layout.isNoteInWater ? .white : .primary)
            if layout.areButtonsInWater && !layout.isNoteInWater { Spacer(minLength: 0) }
            controls.padding(.top, 20).foregroundStyle(layout.areButtonsInWater ? .white : .primary)
            if !layout.areButtonsInWater { Spacer(minLength: 0) }
        }
        .padding(.top, 20).padding(.bottom, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private var headline: some View {
        if case .scanning(_, let place) = store.scan {
            Text("Checking your Mac").font(.system(size: 34, weight: .bold)).tracking(-0.4)
            Text(place).font(.title3).opacity(0.85).padding(.top, 4)
        } else {
            RollingNumber(value: store.free) { "\(sizeText($0)) free" }
                .font(.system(size: 56, weight: .bold, design: .rounded)).tracking(-1.4)
            Text(store.scan == .never ? "LowTide hasn't looked at this Mac yet." : store.paceText)
                .font(.title3).opacity(0.88).padding(.top, 2)
        }
    }

    @ViewBuilder private var note: some View {
        if !store.isScanning, let date = store.nextFreeDate {
            Label("\(sizeText(store.waiting)) more on \(date.dayAndMonth), when cleaned files leave the Trash", systemImage: "clock")
                .font(.callout).opacity(0.8).padding(.top, 8)
        }
    }

    @ViewBuilder private var controls: some View {
        if case .scanning(let progress, _) = store.scan {
            HStack(spacing: 18) {
                ProgressView(value: progress).tint(layout.areButtonsInWater ? .white : Tide.accent).frame(width: 320)
                Button("Stop") { store.stopScan() }.buttonStyle(WaterButtonStyle(isOnAir: !layout.areButtonsInWater))
            }
        } else if store.scan == .never {
            Button("Scan this Mac") { store.startScan() }.buttonStyle(WaterButtonStyle(isMain: true, isOnAir: !layout.areButtonsInWater))
        } else {
            HStack(spacing: 10) {
                if store.ticked(.everything) > 0.05 {
                    Button("Clean up \(sizeText(store.ticked(.everything)))") { store.sheet = .clean(.everything) }
                        .buttonStyle(WaterButtonStyle(isMain: true, isOnAir: !layout.areButtonsInWater))
                }
                Button("Scan again") { store.startScan() }.buttonStyle(WaterButtonStyle(isOnAir: !layout.areButtonsInWater))
                if let checked = store.lastChecked {
                    // Counts on by itself while the window stays open.
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        Text("Checked \(checked.formatted(.relative(presentation: .named)))")
                    }
                    .font(.callout).opacity(0.7).padding(.leading, 4)
                }
            }
        }
    }
}

// MARK: - Worth fixing

private struct WorthFixingCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let advice = store.advice
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Worth fixing first").padding(.bottom, 8)
            if advice.isEmpty {
                if store.hasScanned {
                    EmptyNote(title: "Nothing urgent", detail: "Your Mac is in good shape.", find: "side-star").frame(height: 220)
                } else {
                    EmptyNote(title: store.isScanning ? "Looking" : "Nothing to show yet", detail: store.isScanning ? "This takes a few seconds." : "Scan this Mac to see what's worth fixing.", symbol: "binoculars").frame(height: 220)
                }
            }
            ForEach(advice) { row($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func row(_ advice: Advice) -> some View {
        HStack(alignment: .center, spacing: 14) {
            GlassTile(symbol: advice.symbol, hue: advice.hue, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(advice.title).font(.body.weight(.semibold))
                Text(advice.detail).font(.callout).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if advice.bytes > 0 { Text(advice.place == .performance ? advice.bytes.memoryText : advice.bytes.sizeText).font(.body.weight(.semibold)).monospacedDigit() }
            Button(advice.place == .performance ? "See memory" : advice.place == .access ? "Give access" : "Review") { store.follow(advice) }
                .frame(width: 96, alignment: .trailing)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(Tide.hairline).frame(height: 1) }
    }
}

// MARK: - What grew

private struct GrewCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let changes = store.growth[.month] ?? Growth.Changes()
        let growers = changes.list.filter { $0.bytes > 0 }.prefix(3)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionTitle("What grew this month")
                Spacer()
                Button("See more") {
                    store.storageTab = .grew
                    store.screen = .storage
                }
                .disabled(!store.hasScanned)
            }
            .padding(.bottom, 4)
            ForEach(growers) { grower in
                HStack(spacing: 10) {
                    GlassTile(symbol: grower.symbol, hue: grower.hue, size: 24)
                    Text(grower.name).frame(width: 150, alignment: .leading)
                    ChangeBar(change: grower.change, largest: growers.first?.change ?? 1, hue: grower.hue)
                }
                .frame(height: 30)
                .accessibilityElement(children: .combine)
            }
            if growers.isEmpty {
                Text(store.hasScanned ? "Nothing grew by more than 50 MB." : "This fills in after the first scan.").foregroundStyle(.secondary).padding(.vertical, 6)
            } else if changes.source == .newFiles {
                Text("Files that arrived in the last 30 days").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

// MARK: - Vital signs

private struct VitalsGrid: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                VitalTile.memory(store)
                VitalTile.processor(store)
            }
            GridRow {
                if let battery = store.now.battery {
                    VitalTile(title: "Battery", value: "\(battery.percent)%", note: battery.note, symbol: battery.symbol, hue: .kelp) {
                        GrowingMeter(value: Double(battery.percent) / 100)
                    }
                } else {
                    VitalTile.graphics(store)
                }
                if store.now.temperature != nil { VitalTile.temperature(store) } else { VitalTile.network(store) }
            }
        }
    }
}

/// One live reading on coloured glass.
struct VitalTile: View {
    let title: String
    let value: String
    let note: String
    let symbol: String
    let hue: Hue
    let plot: AnyView

    init(title: String, value: String, note: String, symbol: String, hue: Hue, @ViewBuilder plot: () -> some View) {
        self.title = title
        self.value = value
        self.note = note
        self.symbol = symbol
        self.hue = hue
        self.plot = AnyView(plot())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.callout.weight(.medium)).labelStyle(.titleAndIcon)
            Text(value)
                .font(.system(size: 25, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(note).font(.caption).lineLimit(1)
            Spacer(minLength: 4)
            plot
        }
        .foregroundStyle(hue.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 134)
        .background { SeaGlass(outline: RoundedRectangle(cornerRadius: 17, style: .continuous), hue: hue, shine: 0.55) }
        .shadow(color: hue.deep.opacity(0.3), radius: 9, y: 5)
        .accessibilityElement(children: .combine)
    }

    static func memory(_ store: AppStore) -> VitalTile {
        VitalTile(title: "Memory", value: store.now.memoryUsed.memoryText, note: store.now.memoryNote, symbol: "memorychip", hue: .violet) {
            GrowingMeter(value: store.now.memoryShare)
        }
    }
    static func processor(_ store: AppStore) -> VitalTile {
        VitalTile(title: "Processor", value: "\(Int(store.now.processor.rounded()))%", note: store.now.processorNote, symbol: "cpu", hue: .ocean) {
            Sparkline(values: store.processor, color: .white, range: 0...max(45, (store.processor.max() ?? 0) * 1.1), slots: AppStore.kept).frame(height: 26)
        }
    }
    static func graphics(_ store: AppStore) -> VitalTile {
        let use = store.now.graphics ?? 0
        return VitalTile(title: "Graphics", value: "\(Int(use.rounded()))%", note: use < 30 ? "Quiet" : use < 70 ? "Working" : "Very busy", symbol: "display", hue: .rose) {
            Sparkline(values: store.graphics, color: .white, range: 0...max(30, (store.graphics.max() ?? 0) * 1.1), slots: AppStore.kept).frame(height: 26)
        }
    }
    static func temperature(_ store: AppStore) -> VitalTile {
        let degrees = Measurement(value: store.now.temperature ?? 0, unit: UnitTemperature.celsius)
        return VitalTile(title: "Temperature", value: degrees.formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))), note: store.now.temperatureNote, symbol: "thermometer.medium", hue: .coral) {
            Sparkline(values: store.temperature, color: .white, range: 30...max(70, (store.temperature.max() ?? 0) + 5), slots: AppStore.kept).frame(height: 26)
        }
    }
    static func network(_ store: AppStore) -> VitalTile {
        VitalTile(title: "Network", value: speedText(store.now.download), note: "Down. Up \(speedText(store.now.upload))", symbol: "arrow.down.circle.fill", hue: .lagoon) {
            Sparkline(values: store.download, color: .white, range: 0...max(1, (store.download.max() ?? 0) * 1.1), slots: AppStore.kept).frame(height: 26)
        }
    }
}

/// "2.4 MB/s", or "180 KB/s" when it's slow.
nonisolated func speedText(_ bytes: Double) -> String {
    bytes < 1_000_000 ? "\(Int((bytes / 1000).rounded())) KB/s" : "\((bytes / 1e6).formatted(.number.precision(.fractionLength(1)))) MB/s"
}

/// A white meter that fills up when it appears.
struct GrowingMeter: View {
    let value: Double
    @State private var shown = 0.0
    @Environment(\.isStill) private var isStill

    var body: some View {
        MeterBar(value: isStill ? value : shown, color: .white)
            .onAppear { withAnimation(.spring(response: 1, dampingFraction: 0.85).delay(0.25)) { shown = value } }
            .onChange(of: value) { withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { shown = value } }
    }
}

private struct SecurityCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let check = store.security ?? SecurityCheck()
        let isFine = check.off.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GlassTile(symbol: isFine ? "checkmark.shield.fill" : "exclamationmark.shield.fill", hue: isFine ? .kelp : .amber, size: 28)
                SectionTitle("Security check")
                Spacer()
                if check.parts.isEmpty {
                    ProgressView().controlSize(.small)
                } else {
                    StatusTag(
                        text: isFine ? "All on" : "\(check.on) of \(check.parts.count) on",
                        symbol: isFine ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: isFine ? Tide.good : Tide.warning
                    )
                }
            }
            HStack(spacing: 14) {
                ForEach(SecurityCheck.Part.allCases.filter { check.parts[$0] == true }) { part in
                    StatusTag(text: part.rawValue, symbol: "checkmark.circle.fill", color: Tide.good).help(part.what)
                }
            }
            ForEach(check.off) { part in
                HStack {
                    StatusTag(text: "\(part.rawValue) is off", symbol: "exclamationmark.triangle.fill", color: Tide.warning).help(part.what)
                    Spacer()
                    Button("Turn on") { ThisMac.open(part.settings) }.controlSize(.small).help("Opens System Settings")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}
