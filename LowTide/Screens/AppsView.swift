import SwiftUI

struct AppsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            if store.hasScanned || store.appsTab == .startup {
                header.padding(16).risesIn(0)
                switch store.appsTab {
                case .installed: InstalledAppsView()
                case .unused: UnusedAppsView()
                case .updates: UpdatesView()
                case .startup: StartupView()
                }
            } else {
                NeedsScan(title: "See what each app really uses", screen: .apps)
            }
        }
        .toolbar { ToolbarItem(placement: .principal) { TabPicker(selection: $store.appsTab) } }
    }

    private var header: some View {
        let apps = store.apps, unused = store.unusedApps, updates = store.updatable.count
        let startupMemory = store.startup.filter(\.isOn).reduce(0) { $0 + $1.memory }
        let text: (title: String, detail: String) = switch store.appsTab {
        case .installed: ("\(apps.reduce(0) { $0 + $1.bytes }.sizeText) in \(count(apps.count, "app"))", "Each app with everything it stores on your Mac.")
        case .unused: (unused.isEmpty ? "No forgotten apps" : "\(unused.reduce(0) { $0 + $1.bytes }.sizeText) in apps you don't use", "Not opened for 6 months or more.")
        case .updates:
            switch store.updateCheck {
            case .never: ("Look for newer versions", "LowTide goes online only when you ask it to.")
            case .checking: ("Looking for updates", "This takes a few seconds.")
            case .done: (updates == 0 ? "Everything is up to date" : count(updates, "update"), "Asked Apple about App Store apps, and each other app's own update address.")
            }
        case .startup: (startupMemory > 0 ? "\(startupMemory.memoryText) of memory in use from login" : count(store.startup.filter(\.isOn).count, "startup item") + " on", "Turn off what you don't need every day. You can still open these apps yourself.")
        }
        return SeaHeader(hue: Screen.apps.hue, symbol: Screen.apps.symbol, title: text.title, detail: text.detail, level: 0.62) {
            HStack(spacing: -8) { ForEach(pictured) { AppIcon(id: $0.id, path: $0.bundle.path, size: 42) } }
        }
    }

    /// The largest apps this tab is about.
    private var pictured: [InstalledApp] {
        let list = switch store.appsTab {
        case .installed: store.apps
        case .unused: store.unusedApps
        case .updates: store.updatable
        case .startup: store.apps.filter { app in store.startup.contains { $0.isOn && $0.bundleID == app.id } }
        }
        return Array(list.sorted { $0.bytes > $1.bytes }.prefix(5))
    }
}

// MARK: - Installed

private struct InstalledAppsView: View {
    @Environment(AppStore.self) private var store
    @State private var selection: InstalledApp.ID?

    var body: some View {
        let apps = store.apps.sorted { $0.bytes > $1.bytes }
        let current = apps.first { $0.id == selection } ?? apps.first
        HStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(apps) { item in
                        Button { withAnimation(.snappy(duration: 0.28)) { selection = item.id } } label: {
                            HStack(spacing: 12) {
                                AppIcon(id: item.id, path: item.bundle.path, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                    Text(item.daysUnused.map { "Opened \(ago($0))" } ?? "No record of it being opened").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(item.bytes.sizeText).monospacedDigit().fontWeight(.medium)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(item.id == current?.id ? AppLook.hue(item.id).base.opacity(0.16) : .clear, in: .rect(cornerRadius: 11, style: .continuous))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .frame(width: 372)

            if let current { AppDetail(item: current).id(current.id).transition(.opacity.combined(with: .offset(x: 14))) }
        }
    }
}

private struct AppDetail: View {
    enum Question: Identifiable { case uninstall, reset; var id: Self { self } }

    let item: InstalledApp
    @Environment(AppStore.self) private var store
    @State private var question: Question?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    AppIcon(id: item.id, path: item.bundle.path, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.title2.bold())
                        Text(origin).foregroundStyle(.secondary)
                    }
                    Spacer()
                    RollingNumber(value: item.bytes.gb).font(.system(size: 30, weight: .bold, design: .rounded))
                }
                VStack(spacing: 0) {
                    part("App", "The app itself", item.appBytes, .ocean)
                    Rectangle().fill(Tide.hairline).frame(height: 1)
                    part("Your data", "Settings, projects and downloads", item.dataBytes, .violet)
                    Rectangle().fill(Tide.hairline).frame(height: 1)
                    part("Caches", "Comes back by itself", item.cacheBytes, .kelp)
                }
                .card(padding: 0)
                HStack(spacing: 10) {
                    Button("Uninstall…") { question = .uninstall }.buttonStyle(.borderedProminent).disabled(!item.isRemovable)
                    Button("Clear caches only") { Task { await store.clear(item, everything: false) } }
                        .disabled(item.cacheBytes == 0)
                    Button("Reset to new…") { question = .reset }
                        .disabled(item.cacheBytes + item.dataBytes == 0 || !item.isRemovable)
                        .help("Keeps the app and removes its settings and data")
                    Spacer()
                    Button("Show in Finder") { ThisMac.showInFinder([item.bundle.path]) }
                }
                .controlSize(.large)
                .disabled(store.isBusy)
                Text(footnote).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
        }
        .confirmationDialog(question == .reset ? "Reset \(item.name)?" : "Uninstall \(item.name)?", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { question in
            if question == .reset {
                Button("Move \((item.dataBytes + item.cacheBytes).sizeText) to the Trash") { Task { await store.clear(item, everything: true) } }
            } else {
                uninstallButtons(item, store)
            }
        } message: { question in
            Text((question == .reset ? "The app stays, and starts as if it were new. " : "") + warning(item))
        }
    }

    private var origin: String {
        let source = switch item.bundle.source {
        case .appStore: "from the App Store"
        case .homebrew: "from Homebrew"
        case .website: "from its website"
        }
        return item.bundle.version.isEmpty ? "Installed \(source)" : "Version \(item.bundle.version), \(source)"
    }

    private var footnote: String {
        if !item.isRemovable { return "This app is part of macOS, so it can't be removed." }
        let base = "Uninstalling moves the app and everything it stored to the Trash. You can put it back for 7 days."
        let password = item.bundle.source == .appStore ? " Apps from the App Store belong to macOS, so Finder asks for your password." : ""
        return base + password + (store.hasFullAccess ? "" : " Without Full Disk Access, data inside the app's own container isn't counted and stays.")
    }

    private func part(_ title: String, _ detail: String, _ bytes: Int64, _ hue: Hue) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .frame(width: 230, alignment: .leading)
            MeterBar(value: Double(bytes) / Double(max(item.bytes, 1)), color: hue.action)
            Text(bytes.sizeText).monospacedDigit().frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

@ViewBuilder private func uninstallButtons(_ item: InstalledApp, _ store: AppStore) -> some View {
    Button("Move \(item.bytes.sizeText) to the Trash") { Task { await store.uninstall(item) } }
    if item.dataBytes > 0 {
        Button("Keep its data, move \((item.appBytes + item.cacheBytes).sizeText)") { Task { await store.uninstall(item, keepsData: true) } }
    }
}

/// What to know before an app's files go.
private func warning(_ item: InstalledApp) -> String {
    (ThisMac.isOpen(item.id) ? "\(item.name) is open, so LowTide quits it first. " : "")
        + (item.dataBytes > 0 ? "Its data includes notes or projects that it keeps in its own folder. " : "")
        + "You can put everything back for 7 days. After that it's gone for good."
}

// MARK: - Lists

/// A list of apps with one control on the right of each row.
private struct AppList<Item: Identifiable, Trailing: View>: View {
    let items: [Item]
    let app: (Item) -> (id: String, name: String, path: String?)
    let note: (Item) -> String
    var footer: AnyView?
    @ViewBuilder let trailing: (Item) -> Trailing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Rectangle().fill(Tide.hairline).frame(height: 1) }
                        let app = app(item)
                        HStack(spacing: 14) {
                            AppIcon(id: app.id, path: app.path, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).fontWeight(.medium)
                                Text(note(item)).font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                            trailing(item)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 11)
                    }
                }
                .card(padding: 0)
                footer
            }
            .padding(.horizontal, 24).padding(.vertical, 8)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct UnusedAppsView: View {
    @Environment(AppStore.self) private var store
    @State private var asking: InstalledApp?

    var body: some View {
        let unused = store.unusedApps
        if unused.isEmpty {
            EmptyNote(title: "You use everything", detail: "Every app was opened in the last 6 months, as far as macOS knows.", find: "side-half")
        } else {
            AppList(items: unused, app: { ($0.id, $0.name, $0.bundle.path) }, note: { "Last opened \(ago($0.daysUnused ?? 0))" }) { item in
                Text(item.bytes.sizeText).monospacedDigit().fontWeight(.medium)
                Button("Uninstall…") { asking = item }.disabled(store.isBusy)
            }
            .confirmationDialog("Uninstall \(asking?.name ?? "")?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { item in
                uninstallButtons(item, store)
            } message: { item in
                Text(warning(item))
            }
        }
    }
}

private struct UpdatesView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let waiting = store.updatable
        if store.updateCheck == .never {
            VStack(spacing: 18) {
                GlassTile(symbol: "arrow.down.app.fill", hue: .rose, size: 76)
                Text("Check for updates").font(.title2.bold())
                Text("LowTide asks Apple about your App Store apps, and asks each other app's own update address. For the rest it downloads a public list and compares it here.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 400)
                Button("Check now") { Task { await store.checkForUpdates() } }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.updateCheck == .checking && waiting.isEmpty {
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if waiting.isEmpty {
            VStack(spacing: 0) {
                EmptyNote(title: "Everything is up to date", detail: summary, find: "side-turret")
                Button("Check again") { Task { await store.checkForUpdates() } }.padding(.bottom, 40)
            }
        } else {
            AppList(
                items: waiting, app: { ($0.id, $0.name, $0.bundle.path) }, note: { "\($0.bundle.version) to \(store.updates[$0.id]?.version ?? ""), \($0.bundle.source.rawValue)" },
                footer: AnyView(HStack {
                    Text(summary).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check again") { Task { await store.checkForUpdates() } }.disabled(store.updateCheck == .checking)
                })
            ) { item in
                if store.updating == item.id {
                    ProgressView().controlSize(.small)
                    Text("Updating").foregroundStyle(.secondary)
                } else if let way = store.updates[item.id]?.way {
                    Button(label(way)) { Task { await store.update(item) } }.help(hint(way)).disabled(store.updating != nil)
                }
            }
        }
    }

    private var summary: String {
        guard case .done(let date, let failures) = store.updateCheck else { return "Looking for updates" }
        return "Checked \(date.formatted(.relative(presentation: .named)))." + (failures > 0 ? " \(count(failures, "place")) didn't answer." : "")
    }

    private func label(_ way: AppUpdate.Way) -> String {
        switch way {
        case .appStore: "Open App Store"
        case .homebrew: "Update"
        case .inApp: "Open to update"
        case .website: "Open website"
        }
    }

    private func hint(_ way: AppUpdate.Way) -> String {
        switch way {
        case .appStore: "Opens its page, with the Update button"
        case .homebrew(let name): "Runs brew upgrade --cask \(name)"
        case .inApp: "This app updates itself once it's open"
        case .website: "Download the new version there"
        }
    }
}

private struct StartupView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Group {
            if store.startup.isEmpty {
                VStack(spacing: 0) {
                    EmptyNote(title: "Nothing starts by itself", detail: "No app added a background item to this Mac.", find: "side-star")
                    Button("Open Login Items in System Settings") { ThisMac.openLoginItems() }.padding(.bottom, 40)
                }
            } else {
                AppList(
                    items: store.startup, app: { item in (item.bundleID ?? item.id, item.name, item.bundleID.flatMap { id in store.apps.first { $0.id == id }?.bundle.path }) },
                    note: { $0.memory > 0 ? "\($0.kind), uses \($0.memory.memoryText)" : $0.kind },
                    footer: AnyView(HStack {
                        Text("Apps under Open at Login are managed by macOS.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { ThisMac.openLoginItems() }
                    })
                ) { item in
                    if item.file != nil {
                        Toggle(item.name, isOn: Binding(get: { item.isOn }, set: { isOn in Task { await store.setStartup(item, on: isOn) } })).toggleStyle(.switch).labelsHidden()
                    } else {
                        Text(item.isOn ? "On" : "Off").foregroundStyle(.secondary)
                        Button("Change…") { ThisMac.openLoginItems() }.help("macOS lets only System Settings change this one")
                    }
                }
            }
        }
        .task { await store.loadStartup() }
    }
}
