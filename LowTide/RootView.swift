import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(BeachTheme.key) private var hasBeach = true
    @State private var isAwake = true
    @State private var rest = RestTimer()
    /// Where the list in the sidebar ends. The beach starts below it.
    @State private var listEnd: CGFloat = 0

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: Binding<Screen?>(get: { store.screen }, set: { if let screen = $0 { store.screen = screen } })) {
                ForEach(Screen.allCases) { screen in
                    Label {
                        Text(screen.title)
                    } icon: {
                        GlassTile(symbol: screen.symbol, hue: screen.hue, size: 23)
                            .symbolEffect(.bounce, value: store.screen == screen)
                    }
                    .padding(.vertical, 3)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { if screen == Screen.allCases.last { listEnd = $0 } }
                    .tag(screen)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarFooter(listEnd: listEnd) }
        } detail: {
            ScreenView(screen: store.screen)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(store.screen)
                .background(SeaPage(hue: store.screen.hue))
                .navigationTitle(store.screen.title)
                .toolbar {
                    if store.isDemo {
                        if #available(macOS 26.0, *) {
                            // A label, not a button, so it goes without the glass capsule.
                            ToolbarItem(placement: .primaryAction) { SampleDataTag() }.sharedBackgroundVisibility(.hidden)
                        } else {
                            ToolbarItem(placement: .primaryAction) { SampleDataTag() }
                        }
                    }
                }
        }
        .tint(store.screen.hue.action)
        .animation(.easeInOut(duration: 0.35), value: store.screen)
        .sheet(item: $store.sheet) { sheet in
            switch sheet {
            case .clean(let area): CleanSheet(area: area)
            case .access: SetupSheet()
            }
        }
        .alert(store.notice?.title ?? "", isPresented: Binding(get: { store.notice != nil && store.sheet == nil }, set: { if !$0 { store.notice = nil } }), presenting: store.notice) { _ in
        } message: { notice in
            Text(notice.detail)
        }
        .environment(\.isAwake, isAwake)
        .environment(\.hasBeach, hasBeach)
        .onContinuousHover { _ in wake() }
        .onChange(of: store.screen) { wake(now: true) }
        .onAppear { wake(now: true) }
    }

    /// Keeps the water moving while someone is here, and lets it rest 12 seconds after the last movement.
    private func wake(now: Bool = false) {
        guard now || !isAwake || rest.last.duration(to: .now) > .seconds(1) else { return }
        rest.last = .now
        isAwake = true
        rest.task?.cancel()
        rest.task = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { isAwake = false }
        }
    }
}

private final class RestTimer {
    var last = ContinuousClock.now
    var task: Task<Void, Never>?
}

struct ScreenView: View {
    let screen: Screen
    var body: some View {
        switch screen {
        case .overview: OverviewView()
        case .storage: StorageView()
        case .cleanup: JunkBrowser(area: .everyday)
        case .developer: JunkBrowser(area: .developer)
        case .apps: AppsView()
        case .performance: PerformanceView()
        case .history: HistoryView()
        }
    }
}

struct SidebarFooter: View {
    let listEnd: CGFloat
    @Environment(AppStore.self) private var store
    @Environment(\.hasBeach) private var hasBeach
    @Environment(\.isAwake) private var isAwake
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero
    /// For small words that would be too pale on the sand.
    private let onSand = Color(light: 0x5B4526, dark: 0xD3D7E0)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TideWater(
                    level: (store.used - store.waiting) / store.capacity,
                    waitingLevel: store.used / store.capacity,
                    waveHeight: 1.1, waveLength: 30
                )
                .environment(\.isStill, true)
                .frame(width: 30, height: 38)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(sizeText(store.free)) free").font(.callout.weight(.semibold))
                    Text("of \(sizeText(store.capacity))").font(.caption).foregroundStyle(hasBeach ? AnyShapeStyle(onSand) : AnyShapeStyle(.secondary))
                }
            }
            .accessibilityElement(children: .combine)

            if !store.hasFullAccess {
                Button { store.sheet = .access } label: {
                    Label("Limited access", systemImage: "lock.trianglebadge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(hasBeach ? AnyShapeStyle(Color(light: 0x07497A, dark: 0x9BD6F7)) : AnyShapeStyle(.link))
                }
                .buttonStyle(.link)
                .help("LowTide can't see some folders yet. Click to fix it.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .background(alignment: .bottom) {
            if hasBeach && frame.height > 0 {
                SidebarBeach(
                    words: frame.height, hasCrab: store.screen != .overview, isMoving: isAwake && !reduceMotion && activeState != .inactive,
                    isNight: colorScheme == .dark
                )
                .frame(height: max(frame.height + 50, min(frame.height + 262, frame.maxY - listEnd - 6)))
                .accessibilityHidden(true)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.5), value: hasBeach)
    }
}
