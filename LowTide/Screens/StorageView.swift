import Charts
import SwiftUI

struct StorageView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Group {
            switch store.storageTab {
            case .map: StorageMap()
            case .grew: GrowthView()
            case .files: BigFilesView()
            }
        }
        .toolbar { ToolbarItem(placement: .principal) { TabPicker(selection: $store.storageTab) } }
    }
}

/// Switches between the views of a screen. Lives in the toolbar.
struct TabPicker<Tab: CaseIterable & Identifiable & Hashable & RawRepresentable<String>>: View where Tab.AllCases: RandomAccessCollection {
    @Binding var selection: Tab

    var body: some View {
        Picker("View", selection: $selection) {
            ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - What grew

struct GrowthView: View {
    @Environment(AppStore.self) private var store
    @State private var range = GrowthRange.quarter
    @State private var picked: Date?

    var body: some View {
        if store.hasScanned {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(headline.title).font(.title.bold()).tracking(-0.3)
                                Text(headline.detail).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Range", selection: $range) {
                                ForEach(GrowthRange.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        if points.count > 1 { chart } else { firstDay }
                    }
                    .card(padding: 20)
                    .risesIn(0)
                    growers.risesIn(1)
                }
                .padding(20)
            }
        } else {
            NeedsScan(title: "See what grew", screen: .storage)
        }
    }

    private var headline: (title: String, detail: String) {
        let free = "\(sizeText(store.free)) is free."
        if store.isAlmostFull { return (store.space.isFull ? "Your disk is full" : "Your disk is almost full", "Apps may not be able to save your work. \(free)") }
        guard let pace = store.pace else { return ("Getting to know your pace", "LowTide needs a week of readings to say when your disk will be full. \(free)") }
        let monthly = Int64(pace.perMonth)
        if let full = store.fullDate { return ("Full around \(full.comingDay)", "You're adding about \(monthly.sizeText) a month, and \(free)") }
        return monthly > 300_000_000 ? ("Years of room left", "You're adding about \(monthly.sizeText) a month, and \(free)") : ("Not filling up", "Your disk stays about the same. \(free)")
    }

    /// A chart needs two days.
    private var firstDay: some View {
        HStack(spacing: 16) {
            GlassTile(symbol: "calendar.badge.clock", hue: .ocean, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("The record starts today, with \(sizeText(store.used)) used").font(.headline)
                Text("Keep LowTide open and a line appears here from tomorrow.").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 24)
    }

    // MARK: Chart

    private var points: [UsedPoint] { store.usedHistory.filter { $0.date > .daysAgo(Double(range.rawValue)) } }

    private var chart: some View {
        let points = points, now = Date.now
        let perDay = (store.pace?.perDay ?? 0) / 1e9
        let daysToFull = perDay > 0 ? store.free / perDay : .infinity
        let days = max(1, now.timeIntervalSince(points.first?.date ?? now) / 86_400)
        // Looks ahead a bit further than back, but never past the day the disk is full.
        let horizon = perDay > 0 ? min(daysToFull, days * 1.3) : 0
        let reachesFull = horizon >= daysToFull - 0.5
        let lowest = points.map(\.gb).min() ?? 0, highest = max(points.map(\.gb).max() ?? 0, store.used + perDay * horizon)
        let step = [5.0, 10, 25, 50, 100, 200, 500].first { (highest - lowest) / $0 <= 5 } ?? 1000
        let floor = max(0, (lowest / step).rounded(.down) * step - step * 0.5)
        // The line for a full disk only fits when the disk is getting there.
        let showsFull = reachesFull || store.capacity - highest < (highest - floor)
        let ceiling = showsFull ? store.capacity + (store.capacity - floor) * 0.12 : highest + (highest - floor) * 0.25
        let cleanups = store.records.filter { $0.freed.map { $0 > points.first?.date ?? now } ?? false && $0.gb > (ceiling - floor) * 0.03 }.sorted { $0.bytes > $1.bytes }.prefix(2)

        return Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Day", point.date), yStart: .value("Floor", floor), yEnd: .value("Used", point.gb))
                    .foregroundStyle(LinearGradient(colors: [Hue.ocean.base.opacity(0.38), Hue.ocean.base.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Day", point.date), y: .value("Used", point.gb), series: .value("Line", "Used"))
                    .foregroundStyle(Hue.ocean.action)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            if horizon > 0 {
                ForEach([0, horizon], id: \.self) { day in
                    LineMark(x: .value("Day", Date.inDays(day)), y: .value("Used", store.used + perDay * day), series: .value("Line", "Forecast"))
                        .foregroundStyle(Hue.coral.action)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 7]))
                }
            }
            if showsFull {
                RuleMark(y: .value("Full", store.capacity))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 5) {
                        Text("Disk full, \(sizeText(store.capacity))").font(.caption).foregroundStyle(.secondary)
                    }
            }
            ForEach(cleanups) { record in
                // Sits on the last reading before the space came back, where the line drops.
                if let freed = record.freed, let before = points.last(where: { $0.date < freed }) {
                    PointMark(x: .value("Day", before.date), y: .value("Used", before.gb))
                        .symbolSize(60).foregroundStyle(Hue.kelp.action)
                        .annotation(position: .topLeading, spacing: 4) {
                            Text("Cleaned \(sizeText(record.gb))").font(.caption).foregroundStyle(.secondary)
                        }
                }
            }
            PointMark(x: .value("Day", now), y: .value("Used", store.used))
                .symbolSize(110).foregroundStyle(Hue.ocean.action)
                .annotation(position: .bottomTrailing, spacing: 4) {
                    Text("Today, \(sizeText(store.used))").font(.callout.weight(.semibold))
                }
            if reachesFull, let full = store.fullDate {
                PointMark(x: .value("Day", Date.inDays(horizon)), y: .value("Used", store.capacity))
                    .symbolSize(110).foregroundStyle(Hue.coral.action)
                    // Above the line for a full disk, because the forecast comes up from below.
                    .annotation(position: .topLeading, spacing: 5) {
                        Text(full.comingDay).font(.callout.weight(.semibold))
                    }
            }
            if let picked, let point = nearest(to: picked, in: points) {
                RuleMark(x: .value("Day", point.date))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(point.date.formatted(.dateTime.day().month().year())).font(.caption).foregroundStyle(.secondary)
                            Text("\(sizeText(point.gb)) used").font(.callout.weight(.semibold))
                        }
                        .card(padding: 8)
                    }
            }
        }
        .chartXSelection(value: $picked)
        // Leaves room on the right for "Today" when there's no forecast.
        .chartXScale(domain: (points.first?.date ?? now)...Date.inDays(max(horizon, days * 0.22)))
        .chartYScale(domain: floor...ceiling)
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: step)) { value in
                AxisGridLine().foregroundStyle(Tide.hairline)
                AxisValueLabel { if let gb = value.as(Double.self) { Text("\(Int(gb)) GB") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 7)) { _ in
                AxisValueLabel(format: days > 200 ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated))
            }
        }
        .frame(height: 290)
        .drawsIn()
        .id(range)
        .accessibilityLabel("Used space over the last \(range.label), with a forecast")
    }

    private func nearest(to date: Date, in points: [UsedPoint]) -> UsedPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    // MARK: Growers

    private var growers: some View {
        let changes = store.growth[range] ?? Growth.Changes(), list = Array(changes.list.prefix(12))
        let largest = list.map { abs($0.change) }.max() ?? 1
        let net = list.reduce(0) { $0 + $1.change }
        let isNewFiles = changes.source == .newFiles
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(isNewFiles ? "Files that arrived in \(range.label)" : "What changed in \(range.label)")
                Spacer()
                if !list.isEmpty && !isNewFiles { Text("\(net.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always()))) GB overall").foregroundStyle(.secondary) }
            }
            if isNewFiles {
                Text("LowTide compares days once its own record goes back that far. Until then, it counts new files.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer().frame(height: 6)
            ForEach(list) { grower in
                HStack(spacing: 12) {
                    GlassTile(symbol: grower.symbol, hue: grower.hue, size: 28)
                    Text(grower.name).frame(width: 170, alignment: .leading)
                    ChangeBar(change: grower.change, largest: largest, hue: grower.hue, hasDecreases: list.contains { $0.change < 0 })
                }
                .frame(height: 38)
                .accessibilityElement(children: .combine)
            }
            if list.isEmpty { Text("Nothing changed by more than 50 MB.").foregroundStyle(.secondary).padding(.vertical, 8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 20)
        .id(range)
    }
}

/// A bar that grows right for bigger and left for smaller, from a shared zero line.
struct ChangeBar: View {
    let change: Double
    let largest: Double
    let hue: Hue
    var hasDecreases = false
    @State private var isGrown = false
    @Environment(\.isStill) private var isStill

    var body: some View {
        GeometryReader { geo in
            let zero = hasDecreases ? geo.size.width * 0.24 : 0
            let room = change >= 0 ? geo.size.width - zero - 80 : zero - 76
            let width = max(3, room * abs(change) / largest * (isGrown || isStill ? 1 : 0))
            ZStack(alignment: .leading) {
                if hasDecreases { Rectangle().fill(Tide.hairline).frame(width: 1).offset(x: zero) }
                UnevenRoundedRectangle(
                    topLeadingRadius: change < 0 ? 5 : 0, bottomLeadingRadius: change < 0 ? 5 : 0,
                    bottomTrailingRadius: change >= 0 ? 5 : 0, topTrailingRadius: change >= 0 ? 5 : 0
                )
                .fill(LinearGradient(colors: [hue.base, hue.light.mix(with: hue.base, by: 0.35)], startPoint: change >= 0 ? .leading : .trailing, endPoint: change >= 0 ? .trailing : .leading))
                .frame(width: width, height: 18)
                .offset(x: change >= 0 ? zero : zero - width)
                Text((change < 0 ? "-" : "+") + sizeText(abs(change)))
                    .font(.callout).monospacedDigit()
                    .frame(width: 72, alignment: change >= 0 ? .leading : .trailing)
                    .offset(x: change >= 0 ? zero + width + 8 : zero - width - 80)
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.82).delay(0.2)) { isGrown = true } }
    }
}

// MARK: - Large and old files

struct BigFilesView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", videos = "Videos", archives = "Archives", installers = "Installers", old = "Not opened in a year"
        var id: Self { self }
    }

    @Environment(AppStore.self) private var store
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var selection = Set<BigFile.ID>()
    @State private var order = [KeyPathComparator(\BigFile.bytes, order: .reverse)]

    private var shown: [BigFile] {
        store.files.filter { file in
            let matches = switch filter {
            case .all: true
            case .videos: file.kind == .video
            case .archives: file.kind == .archive
            case .installers: file.kind == .installer
            case .old: file.daysAgo() >= 365
            }
            return matches && (search.isEmpty || file.name.localizedCaseInsensitiveContains(search) || file.folder.localizedCaseInsensitiveContains(search))
        }
        .sorted(using: order)
    }

    var body: some View {
        if store.hasScanned { list } else { NeedsScan(title: "Find large and old files", screen: .storage) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Spacer()
                TextField("Search files", text: $search).textFieldStyle(.roundedBorder).frame(width: 220)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)

            Table(shown, selection: $selection, sortOrder: $order) {
                TableColumn("Name", value: \.name) { file in
                    HStack(spacing: 9) {
                        GlassTile(symbol: file.kind.symbol, hue: file.kind.hue, size: 24)
                        Text(file.name).truncationMode(.middle)
                    }
                    .padding(.vertical, 5)
                    .help(file.name)
                }
                .width(min: 240, ideal: 320)
                TableColumn("Kind", value: \.kindName) { Text($0.kindName).foregroundStyle(.secondary) }.width(ideal: 110)
                TableColumn("Size", value: \.bytes) { file in
                    HStack(spacing: 5) {
                        Text(file.bytes.sizeText).monospacedDigit()
                        if file.sharesSpace {
                            Image(systemName: "square.on.square.dashed").foregroundStyle(.secondary)
                                .help("A copy shares this space, so moving this one frees \(file.frees < 1_000_000 ? "almost nothing" : "only \(file.frees.sizeText)").")
                                .accessibilityLabel("Shares its space with a copy")
                        }
                    }
                }
                .width(ideal: 80)
                TableColumn("Last opened", value: \.last) { file in
                    let days = file.daysAgo()
                    HStack(spacing: 6) {
                        Circle().fill(days >= 365 ? Tide.forgotten : days >= 30 ? Tide.thisYear : Tide.recent).frame(width: 8, height: 8)
                        Text(lastOpenedText(days))
                    }
                    .help(file.isOpenedDateKnown ? file.last.formatted(date: .long, time: .omitted) : "macOS has no record of this being opened, so this is when it last changed.")
                }
                .width(ideal: 140)
                TableColumn("Folder", value: \.folder) { Text($0.folder).foregroundStyle(.secondary).truncationMode(.middle).help($0.folder) }.width(ideal: 180)
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: BigFile.ID.self) { ids in
                if !ids.isEmpty { Button("Show in Finder") { ThisMac.showInFinder(Array(ids)) } }
            } primaryAction: { ids in
                ThisMac.showInFinder(Array(ids))
            }
            .overlay {
                if shown.isEmpty { EmptyNote(title: store.files.isEmpty ? "No large files" : "No matches", detail: store.files.isEmpty ? "Nothing in your folders is larger than 50 MB." : "Try another word or show all files.", symbol: "doc.text.magnifyingglass") }
            }
        }
        .actionBar {
            let chosen = store.files.filter { selection.contains($0.id) }
            Text(chosen.isEmpty ? "Select files to move them to the Trash" : "\(chosen.count) selected, frees \(chosen.reduce(0) { $0 + $1.frees }.sizeText)")
                .foregroundStyle(chosen.isEmpty ? .secondary : .primary)
            Spacer()
            if !chosen.isEmpty { Button("Show in Finder") { ThisMac.showInFinder(chosen.map(\.id)) } }
            Button("Move to Trash") {
                Task { await store.trash(chosen) }
                selection = []
            }
            .buttonStyle(.borderedProminent)
            .disabled(chosen.isEmpty || store.isBusy)
        }
    }
}
