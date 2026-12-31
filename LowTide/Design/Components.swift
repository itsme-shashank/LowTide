import SwiftUI

// MARK: - Surfaces

extension View {
    /// A white (or dark) panel that groups related things.
    func card(padding: CGFloat = 18) -> some View {
        self.padding(padding)
            .background(Tide.surface, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tide.hairline))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Labels

/// Says what happens to something if it is removed.
struct SafetyTag: View {
    let safety: Safety
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: safety.symbol).foregroundStyle(safety.color).imageScale(.small)
            Text(safety.label).foregroundStyle(.secondary)
        }
        .font(.caption)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct StatusTag: View {
    let text: String
    let symbol: String
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

/// Shown when LowTide was opened with sample data, for trying it out or taking pictures.
struct SampleDataTag: View {
    var body: some View {
        Label("Sample data", systemImage: "theatermasks")
            .labelStyle(.titleAndIcon)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .help("LowTide was opened with -demo. Nothing here comes from this Mac, and the buttons don't change anything.")
    }
}

// MARK: - App icons

struct AppIcon: View {
    /// The bundle ID.
    let id: String
    var path: String?
    var size: CGFloat = 30

    /// The app's own icon, or a drawn one when it can't be found.
    private static var cache: [String: NSImage?] = [:]
    private static func icon(_ id: String, _ path: String?) -> NSImage? {
        if let known = cache[id] { return known }
        let place = path.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        let image = place.map { NSWorkspace.shared.icon(forFile: $0) }
        cache[id] = .some(image)
        return image
    }

    var body: some View {
        Group {
            if let image = Self.icon(id, path) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                GlassTile(symbol: AppLook.symbol(id), hue: AppLook.hue(id), size: size * 0.86)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Small charts

struct MeterBar: View {
    let value: Double
    var color = Tide.accent
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.2))
                Capsule().fill(color).frame(width: max(6, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

struct Sparkline: View {
    let values: [Double]
    var color = Tide.accent
    var range: ClosedRange<Double>?
    /// How many values fill the whole width. With fewer, the line starts further right.
    var slots: Int?

    var body: some View {
        GeometryReader { geo in
            let low = range?.lowerBound ?? (values.min() ?? 0)
            let high = range?.upperBound ?? (values.max() ?? 1)
            let span = max(high - low, 0.001)
            let count = max(values.count, slots ?? 0)
            let points = values.enumerated().map { index, value in
                CGPoint(
                    x: geo.size.width * CGFloat(count - values.count + index) / CGFloat(max(count - 1, 1)),
                    y: geo.size.height * (1 - CGFloat((min(max(value, low), high) - low) / span)) * 0.86 + geo.size.height * 0.07
                )
            }
            ZStack {
                Path { path in
                    guard points.count > 1 else { return }
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                    path.addLine(to: CGPoint(x: points[0].x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.1))
                Path { $0.addLines(points) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// Buttons that sit on the water, or above it. The second one is Liquid Glass from macOS 26.
struct WaterButtonStyle: ButtonStyle {
    var isMain = false
    var isOnAir = false

    func makeBody(configuration: Configuration) -> some View {
        let deep = Color(nsColor: NSColor(hex: 0x0A3553))
        let label = configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isMain ? (isOnAir ? .white : deep) : isOnAir ? Color.primary : .white)
            .padding(.horizontal, 18)
            .frame(height: 36)
            .contentShape(.capsule)
        WaterButtonSurface(isMain: isMain, isOnAir: isOnAir) { label }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct WaterButtonSurface<Label: View>: View {
    let isMain: Bool
    let isOnAir: Bool
    @ViewBuilder var label: Label
    @Environment(\.isStill) private var isStill

    var body: some View {
        if isMain {
            label.background(isOnAir ? Tide.accent : .white, in: .capsule)
        } else if #available(macOS 26.0, *), !isStill {
            label.glassEffect(isOnAir ? .regular.interactive() : .clear.interactive(), in: .capsule)
        } else {
            label.background(isOnAir ? Color.primary.opacity(0.08) : .white.opacity(0.18), in: .capsule)
        }
    }
}

// MARK: - Floating controls

extension View {
    /// A small floating control: Liquid Glass from macOS 26, frosted before that.
    func floatingGlass() -> some View { modifier(FloatingGlass()) }
}

private struct FloatingGlass: ViewModifier {
    @Environment(\.isStill) private var isStill
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if isStill {
            // Screenshots can't capture live glass.
            content.background(.white.opacity(colorScheme == .dark ? 0.13 : 0.6), in: .capsule)
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: .capsule)
        }
    }
}

// MARK: - Action bar

extension View {
    /// An action bar along the bottom of a list, with the list scrolling under it.
    func actionBar(isShown: Bool = true, @ViewBuilder _ bar: @escaping () -> some View) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isShown { ActionBarSurface { HStack(spacing: 12) { bar() }.controlSize(.large) } }
        }
    }
}

/// Floats on Liquid Glass from macOS 26, and is a plain bar before that.
private struct ActionBarSurface<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.isStill) private var isStill

    var body: some View {
        if #available(macOS 26.0, *) {
            let bar = content.padding(.leading, 24).padding(.trailing, 12).frame(height: 58)
            Group {
                // Pictures can't capture live glass.
                if isStill { bar.background(Tide.surface.opacity(0.9), in: .capsule).overlay(Capsule().strokeBorder(Tide.hairline)) } else { bar.glassEffect(.regular, in: .capsule) }
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
        } else {
            content
                .padding(.horizontal, 20)
                .frame(height: 60)
                .background(Tide.surface)
                .overlay(alignment: .top) { Rectangle().fill(Tide.hairline).frame(height: 1) }
        }
    }
}

// MARK: - Empty states

struct EmptyNote: View {
    let title: String
    let detail: String
    var symbol = "checkmark.circle"
    /// A picture of something from the beach, for the beach theme.
    var find: String?
    @Environment(\.hasBeach) private var hasBeach

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                if hasBeach, let find { Find(name: find, size: 84) } else { Image(systemName: symbol) }
            }
        } description: {
            Text(detail)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown on screens that need a scan first, and while the first one runs.
struct NeedsScan: View {
    let title: String
    let screen: Screen
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: 18) {
            GlassTile(symbol: screen.symbol, hue: screen.hue, size: 76)
            if case .scanning(let progress, let place) = store.scan {
                Text("Checking your Mac").font(.title2.bold())
                ProgressView(value: progress).frame(width: 260)
                Text(place).font(.callout).foregroundStyle(.secondary)
                Button("Stop") { store.stopScan() }
            } else {
                Text(title).font(.title2.bold())
                Text("LowTide only looks. It takes a few seconds, and your files never leave your Mac.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 340)
                Button("Scan this Mac") { store.startScan() }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
