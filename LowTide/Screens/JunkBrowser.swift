import SwiftUI

/// Cleanup and Developer share this layout: groups on the left, an explanation and the items on the right.
struct JunkBrowser: View {
    let area: CleanArea
    @Environment(AppStore.self) private var store
    @State private var selection: String?

    private var screen: Screen { area == .developer ? .developer : .cleanup }

    var body: some View {
        let groups = store.binding(area)
        let visible = groups.wrappedValue.filter(isVisible)
        let currentID = visible.contains { $0.id == selection } ? selection : visible.first?.id

        Group {
            if !store.hasScanned {
                NeedsScan(title: area == .developer ? "Find what your tools leave behind" : "Find what's safe to clean", screen: screen)
            } else if visible.isEmpty {
                VStack(spacing: 0) {
                    EmptyNote(title: "All clean", detail: store.isLookingCloser ? "Still checking a few slower things." : "There's nothing left to remove here.", find: "side-scallop")
                    if !store.hasFullAccess && area == .everyday { AccessNote().frame(width: 360).padding(.bottom, 30) }
                }
            } else {
                VStack(spacing: 0) {
                    header(visible).padding(16).risesIn(0)
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                section("Safe to clean", groups, currentID, suggested: true)
                                section("Have a look first", groups, currentID, suggested: false)
                                if store.isLookingCloser { closerNote }
                                if !store.hasFullAccess && area == .everyday { AccessNote().padding(.top, 14) }
                            }
                            .padding(12)
                        }
                        .frame(width: 372)

                        if let index = groups.wrappedValue.firstIndex(where: { $0.id == currentID }) {
                            JunkDetail(group: groups[index])
                                .id(currentID)
                                .transition(.opacity.combined(with: .offset(x: 14)))
                        }
                    }
                }
            }
        }
        .actionBar(isShown: store.hasScanned) {
            let ticked = store.ticked(area)
            VStack(alignment: .leading, spacing: 1) {
                Text(ticked > 0 ? "\(sizeText(ticked)) selected" : "Nothing selected").fontWeight(.semibold)
                Text("Cleaned files stay in the Trash for 7 days, so you can put them back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(ticked > 0 ? "Clean up \(sizeText(ticked))" : "Clean up") { store.sheet = .clean(area) }
                .buttonStyle(.borderedProminent)
                .disabled(ticked == 0 || store.isBusy)
        }
        .onAppear(perform: choose)
        .onChange(of: store.chosenGroup) { choose() }
    }

    /// Opens the list someone came for from the Overview.
    private func choose() {
        guard let id = store.chosenGroup else { return }
        selection = id
        store.chosenGroup = nil
    }

    /// Similar photos stays in the list when it's empty, because LowTide can also look in the Photos app.
    private func isVisible(_ group: JunkGroup) -> Bool { group.bytes > 0 || !group.items.isEmpty || group.id == "photos" && !store.usesPhotosApp && !store.isDemo }

    private var closerNote: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text(area == .developer ? "Asking Docker and Xcode" : "Comparing files and photos").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.top, 14)
    }

    /// The water rises as more is ticked.
    private func header(_ visible: [JunkGroup]) -> some View {
        let found = visible.filter { $0.bytes > 0 }
        let total = found.reduce(0) { $0 + $1.total }
        let ticked = store.ticked(area)
        return SeaHeader(
            hue: screen.hue, symbol: screen.symbol,
            title: ticked > 0 ? "\(sizeText(ticked)) ready to clean" : "Nothing selected",
            detail: "\(sizeText(total)) found in \(count(found.count, "place")). Tick more to clean more.",
            level: 0.3 + 0.62 * ticked / max(total, 0.01)
        ) {
            HStack(spacing: -10) {
                ForEach(visible.filter { $0.ticked > 0 }.prefix(5)) { group in
                    GlassTile(symbol: group.symbol, hue: group.hue, size: 40)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.65), value: visible.filter { $0.ticked > 0 }.map(\.id))
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ groups: Binding<[JunkGroup]>, _ currentID: String?, suggested: Bool) -> some View {
        if groups.wrappedValue.contains(where: { $0.isSuggested == suggested && isVisible($0) }) {
            Text(title)
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, suggested ? 4 : 16).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(groups) { $group in
                if group.isSuggested == suggested && isVisible(group) {
                    row($group, isCurrent: group.id == currentID)
                }
            }
        }
    }

    private func row(_ group: Binding<JunkGroup>, isCurrent: Bool) -> some View {
        HStack(spacing: 10) {
            GroupCheckbox(group: group)
            Button { withAnimation(.snappy(duration: 0.28)) { selection = group.wrappedValue.id } } label: {
                HStack(spacing: 10) {
                    GlassTile(symbol: group.wrappedValue.symbol, hue: group.wrappedValue.hue, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.wrappedValue.name).lineLimit(1)
                        SafetyTag(safety: group.wrappedValue.safety)
                    }
                    Spacer(minLength: 4)
                    if group.wrappedValue.bytes > 0 { Text(group.wrappedValue.bytes.sizeText).monospacedDigit().fontWeight(.medium) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(isCurrent ? group.wrappedValue.hue.base.opacity(0.16) : .clear, in: .rect(cornerRadius: 11, style: .continuous))
    }
}

/// Says what's missing without Full Disk Access, and how to change that.
struct AccessNote: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Some places are hidden", systemImage: "eye.slash.fill").fontWeight(.semibold)
            Text("Mail attachments, Safari's data, the Trash and caches inside apps need Full Disk Access.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Give access") { store.sheet = .access }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }
}

/// Ticks a whole group, and shows a dash when only some of it is ticked. Locked items are left alone.
struct GroupCheckbox: View {
    @Binding var group: JunkGroup
    var body: some View {
        let open = $group.items.filter { !$0.wrappedValue.isLocked && $0.wrappedValue.bytes > 0 }
        Group {
            // Without anything to tick, a shared toggle would show itself as on.
            if open.isEmpty { Toggle(group.name, isOn: .constant(false)).disabled(true) } else { Toggle(sources: open, isOn: \.isOn) { Text(group.name) } }
        }
        .toggleStyle(.checkbox)
        .labelsHidden()
    }
}

private struct JunkDetail: View {
    @Binding var group: JunkGroup
    @Environment(AppStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    GlassTile(symbol: group.symbol, hue: group.hue, size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.name).font(.title2.bold())
                        SafetyTag(safety: group.safety)
                    }
                    Spacer()
                    RollingNumber(value: group.total).font(.system(size: 30, weight: .bold, design: .rounded))
                }
                HStack(alignment: .top, spacing: 24) {
                    note("What it is", group.what)
                    note("If you remove it", group.after)
                }
                if group.id == "photos" && !store.usesPhotosApp && !store.isDemo { photosNote }
                if !group.items.isEmpty {
                    LazyVStack(spacing: 0) {
                        ForEach($group.items) { $item in
                            JunkItemRow(item: $item)
                            if item.id != group.items.last?.id { Rectangle().fill(Tide.hairline).frame(height: 1) }
                        }
                    }
                    .card(padding: 0)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var photosNote: some View {
        HStack(spacing: 14) {
            GlassTile(symbol: "photo.fill", hue: .coral, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Look in the Photos app too").fontWeight(.semibold)
                Text("Pictures are compared on this Mac. macOS asks for your permission first.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Look in Photos") { Task { await store.lookInPhotos() } }
        }
        .card(padding: 14)
    }
}

private struct JunkItemRow: View {
    @Binding var item: JunkItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if item.isLocked {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 16)
                } else {
                    Toggle(item.name, isOn: $item.isOn).toggleStyle(.checkbox).labelsHidden().disabled(item.bytes == 0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text([item.note, item.lock ?? ""].filter { !$0.isEmpty }.joined(separator: ". ")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.bytes.sizeText).monospacedDigit().foregroundStyle(item.isLocked ? .secondary : .primary)
            }
            if !item.shots.isEmpty { ShotStrip(item: $item).padding(.leading, 28) }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .contentShape(.rect)
        .onTapGesture { if !item.isLocked && item.bytes > 0 { item.isOn.toggle() } }
        .contextMenu {
            let paths = item.removal.targets.map(\.path)
            if !paths.isEmpty { Button("Show in Finder") { ThisMac.showInFinder(Array(paths.prefix(20))) } }
        }
    }
}

// MARK: - Choosing photos

/// The shots of one set. Click one to keep it or give it up.
private struct ShotStrip: View {
    @Binding var item: JunkItem

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(item.shots) { shot in
                    Button { withAnimation(Motion.settle) { item.keep(shot.id, !shot.isKept) } } label: { ShotTile(shot: shot) }
                        .buttonStyle(.plain)
                        .help(shot.isKept ? "Stays. Click to give it up." : "Goes. Click to keep it.")
                        .contextMenu { Button("Keep only this one") { withAnimation(Motion.settle) { item.keepOnly(shot.id) } } }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.never)
    }
}

private struct ShotTile: View {
    let shot: Shot
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Tide.hairline)
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }
        .frame(width: 104, height: 78)
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
        .opacity(shot.isKept ? 1 : 0.55)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: shot.isKept ? "checkmark.circle.fill" : "trash.circle.fill")
                .symbolRenderingMode(.palette).foregroundStyle(.white, shot.isKept ? Tide.good : Tide.critical)
                .font(.title3).padding(5)
        }
        .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(shot.isKept ? Tide.good : .clear, lineWidth: 2) }
        .accessibilityLabel(shot.isKept ? "Stays" : "Goes")
        .task(id: shot.id) {
            let shot = shot
            image = await AppStore.away { shot.target == nil ? PhotosApp().image(of: shot.id, size: 220) : PictureFolders.image(Places.thisMac.url(shot.id), size: 220) }
        }
    }
}
