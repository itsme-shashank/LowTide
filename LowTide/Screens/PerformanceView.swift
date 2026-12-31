import Charts
import SwiftUI

struct PerformanceView: View {
    @Environment(AppStore.self) private var store
    @State private var range = MemoryRange.week
    @State private var highlighted: String?
    @State private var picked: Date?
    @State private var quitting: RunningApp?
    /// What the chart shows, by bundle ID.
    @State private var lines: [String: [MemoryPoint]] = [:]
    /// The last 7 days of every app in the list.
    @State private var week: [String: [Double]] = [:]

    var body: some View {
        let shown = Array(store.running.filter { $0.memory >= 100_000_000 }.prefix(12))
        let charted = Array(shown.prefix(6)), hues = AppLook.hues(charted.map(\.id))
        let main = charted.first { $0.id == highlighted } ?? charted.first { store.climbs[$0.id] != nil } ?? charted.first
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                tiles
                history(charted, main, hues).risesIn(5)
                runningList(shown, main, hues).risesIn(6)
            }
            .padding(20)
        }
        .task { await store.watch(apps: true) }
        // Reads the record when another range or other apps are shown, and once a minute after that.
        .task(id: "\(range.rawValue) \(charted.map(\.id).sorted())") {
            while !Task.isCancelled {
                let found = await store.memory(range, of: charted.map(\.id))
                if !Task.isCancelled { lines = found }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: shown.map(\.id).sorted()) {
            let found = await store.memory(.month, of: shown.map(\.id))
            if !Task.isCancelled { week = found.mapValues { $0.filter { $0.date > .daysAgo(7) }.map(\.gb) } }
        }
        .confirmationDialog("Quit \(quitting?.name ?? "")?", isPresented: Binding(get: { quitting != nil }, set: { if !$0 { quitting = nil } }), presenting: quitting) { app in
            Button("Quit and free \(app.memory.memoryText) of memory") { Task { await store.quit(app) } }
        } message: { _ in
            Text("If something isn't saved, the app asks you first.")
        }
    }

    // MARK: Now

    private var tiles: some View {
        HStack(spacing: 12) {
            VitalTile.memory(store).risesIn(0)
            VitalTile.processor(store).risesIn(1)
            VitalTile.graphics(store).risesIn(2)
            if store.now.temperature != nil { VitalTile.temperature(store).risesIn(3) }
            VitalTile.network(store).risesIn(4)
        }
    }

    // MARK: Over time

    private func history(_ charted: [RunningApp], _ main: RunningApp?, _ hues: [String: Hue]) -> some View {
        let points = charted.flatMap { app in (lines[app.id] ?? []) }
        let names = Dictionary(charted.map { ($0.id, $0.name) }) { first, _ in first }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Memory over time").font(.title2.bold())
                    Text(headline(main)).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(MemoryRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if Set(points.map(\.date)).count < 3 {
                HStack(spacing: 16) {
                    GlassTile(symbol: "chart.xyaxis.line", hue: .kelp, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("The record just started").font(.headline)
                        Text("LowTide notes the memory of every app once a minute. Come back in an hour to see the lines.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
            } else {
                chart(points, main, names, hues)
            }
        }
        .card(padding: 20)
    }

    private func chart(_ points: [MemoryPoint], _ main: RunningApp?, _ names: [String: String], _ hues: [String: Hue]) -> some View {
        let mine = points.filter { $0.app == main?.id }, hue = hues[main?.id ?? ""] ?? .ocean
        // Counts in the units people know for memory, where 1 GB is 1,073,741,824 bytes.
        let gb = { (point: MemoryPoint) in Double(point.bytes) / 1_073_741_824 }
        let highest = points.map(gb).max() ?? 1, step = [0.25, 0.5, 1, 2, 4, 8, 16].first { highest / $0 <= 5 } ?? 32
        return Chart {
            ForEach(points.filter { $0.app != main?.id }) { point in
                line(point, gb(point), hues[point.app] ?? .stone, isMain: false)
            }
            ForEach(mine) { point in
                AreaMark(x: .value("Time", point.date), yStart: .value("Floor", 0), yEnd: .value("Memory", gb(point)))
                    .foregroundStyle(LinearGradient(colors: [hue.base.opacity(0.35), hue.base.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                line(point, gb(point), hue, isMain: true)
            }
            if let last = mine.last, let main {
                PointMark(x: .value("Time", last.date), y: .value("Memory", gb(last)))
                    .symbolSize(110).foregroundStyle(hue.action)
                    .annotation(position: .topLeading, spacing: 4) {
                        Text("\(main.name), \(last.bytes.memoryText)").font(.callout.weight(.semibold))
                    }
            }
            if let picked { reading(at: picked, in: points, names, main) }
        }
        .chartXSelection(value: $picked)
        .chartYScale(domain: 0...(highest * 1.18))
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: step)) { value in
                AxisGridLine().foregroundStyle(Tide.hairline)
                AxisValueLabel { if let gb = value.as(Double.self) { Text(step < 1 ? "\(gb.formatted(.number.precision(.fractionLength(0...2)))) GB" : "\(Int(gb)) GB") } }
            }
        }
        .chartXAxis {
            let hours = (points.map(\.date).max() ?? .now).timeIntervalSince(points.map(\.date).min() ?? .now) / 3600
            AxisMarks(values: .automatic(desiredCount: 7)) { _ in
                AxisValueLabel(format: hours < 30 ? .dateTime.hour().minute() : hours < 200 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated))
            }
        }
        .frame(height: 230)
        .drawsIn()
        .id(range)
        .accessibilityLabel("Memory used by each app over the last \(range.rawValue)")
    }

    private func headline(_ app: RunningApp?) -> String {
        guard let app else { return "Reading what every app uses." }
        if store.climbs[app.id] != nil { return "\(app.name) keeps climbing, which often means a memory leak. Quitting and reopening it helps." }
        return "Choose an app below to follow it."
    }

    private func line(_ point: MemoryPoint, _ gb: Double, _ hue: Hue, isMain: Bool) -> some ChartContent {
        LineMark(x: .value("Time", point.date), y: .value("Memory", gb), series: .value("App", point.app))
            .foregroundStyle(hue.action.opacity(isMain ? 1 : 0.4))
            .lineStyle(StrokeStyle(lineWidth: isMain ? 3 : 1.75, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
    }

    @ChartContentBuilder
    private func reading(at date: Date, in points: [MemoryPoint], _ names: [String: String], _ main: RunningApp?) -> some ChartContent {
        let nearest = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date ?? date
        let values = points.filter { abs($0.date.timeIntervalSince(nearest)) < 1 }.sorted { $0.bytes > $1.bytes }
        RuleMark(x: .value("Time", nearest))
            .foregroundStyle(.secondary.opacity(0.5))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(nearest.formatted(.dateTime.weekday().hour().minute())).font(.caption).foregroundStyle(.secondary)
                    ForEach(values) { value in
                        HStack {
                            Text(names[value.app] ?? value.app).fontWeight(value.app == main?.id ? .semibold : .regular).lineLimit(1)
                            Spacer(minLength: 14)
                            Text(value.bytes.memoryText).monospacedDigit()
                        }
                        .font(.caption)
                    }
                }
                .frame(width: 180)
                .card(padding: 9)
            }
    }

    // MARK: Using the most

    private func runningList(_ shown: [RunningApp], _ main: RunningApp?, _ hues: [String: Hue]) -> some View {
        let listed = shown.reduce(0) { $0 + $1.memory }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                SectionTitle("Using the most now")
                Spacer()
                Group {
                    Text("Memory").frame(width: 80, alignment: .trailing)
                    Text("Processor").frame(width: 80, alignment: .trailing)
                    Text("Last 7 days").frame(width: 120, alignment: .leading).padding(.leading, 20)
                    Color.clear.frame(width: 70, height: 1)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            ForEach(shown) { app in
                Rectangle().fill(Tide.hairline).frame(height: 1)
                row(app, isMain: app.id == main?.id, hue: hues[app.id])
            }
            if store.now.memoryUsed > listed {
                Rectangle().fill(Tide.hairline).frame(height: 1)
                row(RunningApp(id: "macos", name: "macOS and everything else", path: nil, memory: store.now.memoryUsed - listed, processor: -1, pids: []), isMain: false, hue: nil)
            }
        }
        .card(padding: 0)
    }

    private func row(_ app: RunningApp, isMain: Bool, hue: Hue?) -> some View {
        HStack(spacing: 0) {
            Button { if hue != nil { withAnimation(.easeInOut(duration: 0.35)) { highlighted = app.id } } } label: {
                HStack(spacing: 12) {
                    AppIcon(id: app.id, path: app.path, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).fontWeight(isMain ? .semibold : .regular)
                        if let climb = store.climbs[app.id] {
                            StatusTag(text: words(climb), symbol: "arrow.up.right", color: Tide.warning)
                        } else {
                            Text(app.pids.isEmpty ? "Managed by macOS" : count(app.pids.count, "process", "processes")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text(app.memory.memoryText).monospacedDigit().fontWeight(.medium).frame(width: 80, alignment: .trailing)
            Text(app.processor < 0 ? "" : "\(app.processor.formatted(.number.precision(.fractionLength(app.processor < 10 ? 1 : 0))))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Group {
                if let values = week[app.id], values.count > 1 {
                    Sparkline(values: values, color: (hue ?? AppLook.hue(app.id)).action, range: 0...max(0.3, (values.max() ?? 0) * 1.1), slots: 42).frame(height: 26)
                } else {
                    Color.clear.frame(height: 26)
                }
            }
            .frame(width: 120).padding(.leading, 20)
            ZStack(alignment: .trailing) {
                Color.clear
                if store.canQuit(app) { Button("Quit") { quitting = app } }
            }
            .frame(width: 70, height: 26)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(isMain ? (hue ?? .stone).base.opacity(0.12) : .clear)
    }

    /// "Climbing for 3 days. It was 1.9 GB at first."
    private func words(_ climb: Climb) -> String {
        let hours = Int(Date.now.timeIntervalSince(climb.since) / 3600)
        return "Climbing for \(hours < 48 ? count(hours, "hour") : count(hours / 24, "day")). It was \(climb.from.memoryText) at first."
    }
}
