import SwiftUI

/// The last look before cleaning, and the receipt afterwards.
struct CleanSheet: View {
    enum Phase {
        case review
        case working(Double)
        case done([CleanupRecord])
    }

    let area: CleanArea
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isStill) private var isStill
    @Environment(\.hasBeach) private var hasBeach
    @State var phase = Phase.review
    @State private var wantsToKeep = true
    @State private var includeGoneForGood = false
    @State private var isDone = false

    var body: some View {
        Group {
            switch phase {
            case .review: review
            case .working(let progress): working(progress)
            case .done(let records): receipt(records)
            }
        }
        .frame(width: 520)
        .tint(Hue.lagoon.action)
        .interactiveDismissDisabled(store.isBusy)
    }

    // MARK: Review

    /// Nothing can wait in the Trash when there's no room to write down where it came from.
    private var keepForAWeek: Bool { wantsToKeep && !store.space.isFull }
    private var trashable: [JunkGroup] { store.groups(area).filter { $0.ticked > 0 && $0.safety != .goneForGood } }
    private var goneForGood: [JunkGroup] { store.groups(area).filter { $0.ticked > 0 && $0.safety == .goneForGood } }
    private func total(_ groups: [JunkGroup]) -> Double { groups.reduce(0) { $0 + $1.ticked } }
    /// iCloud copies and pictures in the Photos app never go through the Trash.
    private func usesTrash(_ group: JunkGroup) -> Bool { group.items.contains { if $0.isOn, case .trash = $0.removal { true } else { false } } }

    private var review: some View {
        let amount = total(trashable) + (includeGoneForGood ? total(goneForGood) : 0)
        let hasTrash = trashable.contains(where: usesTrash)
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Clean up \(sizeText(amount))?").font(.title2.bold())
                Text("Here's what goes. Nothing else is touched.").foregroundStyle(.secondary)
            }

            if !trashable.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(trashable) { group in
                            HStack(spacing: 10) {
                                GlassTile(symbol: group.symbol, hue: group.hue, size: 24)
                                Text(group.name)
                                if !usesTrash(group) { SafetyTag(safety: group.safety) }
                                Spacer()
                                Text(sizeText(group.ticked)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 6)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: min(330, Double(trashable.count) * 36 + 8))
                .card(padding: 0)

                if hasTrash && store.space.isFull {
                    VStack(alignment: .leading, spacing: 5) {
                        StatusTag(text: "These files can't be put back", symbol: "exclamationmark.triangle.fill", color: Tide.warning)
                        Text("Your disk is too full to keep them in the Trash first, so their space is freed right away.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .card(padding: 14)
                } else if hasTrash {
                    VStack(alignment: .leading, spacing: 10) {
                        choice(true, "Keep in the Trash for 7 days", "You can put everything back until \(Date.inDays(Cleaner.daysToKeep).dayAndMonth). The space is freed then.")
                        choice(false, "Free the space now", "These files can't be put back.")
                    }
                }
            }

            if !goneForGood.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    StatusTag(text: "These can't go to the Trash", symbol: "exclamationmark.triangle.fill", color: Tide.warning)
                    ForEach(goneForGood) { group in
                        HStack {
                            Text("\(group.name): \(group.items.filter(\.isOn).map(\.name).joined(separator: ", "))").lineLimit(1)
                            Spacer()
                            Text(sizeText(group.ticked)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Remove them for good", isOn: $includeGoneForGood).toggleStyle(.checkbox)
                }
                .card(padding: 14)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(keepForAWeek && hasTrash ? "Move to Trash" : "Free \(sizeText(amount))") { run() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(amount == 0 || store.isBusy)
            }
            .controlSize(.large)
        }
        .padding(24)
    }

    private func choice(_ value: Bool, _ title: String, _ detail: String) -> some View {
        Button { wantsToKeep = value } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: keepForAWeek == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(keepForAWeek == value ? Hue.lagoon.action : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(keepForAWeek == value ? .isSelected : [])
    }

    // MARK: Working

    private func working(_ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            scene(level: 0.86 - progress * 0.52, bubbles: 40) {
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Text(keepForAWeek ? "Moving to the Trash" : "Freeing space").font(.title2.bold())
            Text("Checking each file hasn't changed since the scan").font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
    }

    /// A small piece of sea at the top of the sheet. The water drops as files go.
    private func scene(level: Double, bubbles: Double, isDone: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        ZStack {
            TideWater(level: level, waitingLevel: level, waveHeight: 4, waveLength: 230, hue: .lagoon, bubbles: bubbles, beach: SeaBeach(ground: .bank, isDone: isDone))
            content().foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
        .frame(height: 132)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
    }

    private func run() {
        // Settled here, because the disk has more room again by the end.
        wantsToKeep = keepForAWeek
        phase = .working(0)
        Task {
            let began = ContinuousClock.now
            let made = await store.clean(area, keep: keepForAWeek, includeGoneForGood: includeGoneForGood) { progress in
                if case .working(let last) = phase, progress > last { withAnimation(.linear(duration: 0.2)) { phase = .working(progress) } }
            }
            // Small cleanups are done in a blink, which would only look like a flicker.
            try? await Task.sleep(until: began + .milliseconds(700))
            withAnimation(Motion.tide) { phase = .done(made) }
        }
    }

    // MARK: Receipt

    private func receipt(_ made: [CleanupRecord]) -> some View {
        let ids = Set(made.map(\.id))
        let live = made.map { record in store.records.first { $0.id == record.id } ?? record }
        let waiting = live.filter(\.isWaiting).reduce(0) { $0 + $1.bytes }
        let freed = live.filter { $0.state == .freed }.reduce(0) { $0 + $1.bytes }
        let inPhotos = live.reduce(Int64(0)) { sum, record in if case .inPhotos = record.state { sum + record.bytes } else { sum } }
        let skipped = made.flatMap(\.skipped)

        return VStack(alignment: .leading, spacing: 18) {
            scene(level: hasBeach ? 0.2 : 0.34, bubbles: 14, isDone: waiting + freed + inPhotos > 0) {
                Image(systemName: waiting + freed + inPhotos > 0 ? "checkmark" : "hand.raised.fill")
                    .font(.system(size: 34, weight: .bold))
                    .frame(width: 74, height: 74)
                    .background { SeaGlass(outline: Circle(), hue: .kelp) }
                    .symbolEffect(.bounce, value: isDone)
                    .scaleEffect(isDone || isStill ? 1 : 0.3)
                    .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.5)) { isDone = true } }
            }
            VStack(alignment: .leading, spacing: 3) {
                if waiting + freed + inPhotos > 0 {
                    HStack(spacing: 6) {
                        RollingNumber(value: (waiting > 0 ? waiting : freed > 0 ? freed : inPhotos).gb)
                        Text(waiting > 0 ? "is in the Trash" : freed > 0 ? "freed" : "is in Recently Deleted")
                    }
                    .font(.title2.bold())
                } else {
                    Text("Nothing was moved").font(.title2.bold())
                }
                Text(explanation(waiting, freed, inPhotos)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 0) {
                figure("Estimated", made.reduce(0) { $0 + $1.estimated }.sizeText)
                Rectangle().fill(Tide.hairline).frame(width: 1, height: 36)
                figure("Measured", made.reduce(0) { $0 + $1.bytes }.sizeText)
                Rectangle().fill(Tide.hairline).frame(width: 1, height: 36)
                figure("Skipped", count(skipped.count, "item"))
            }
            .card(padding: 12)
            if !skipped.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Left alone").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(store.reasons(skipped)).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if waiting > 0 {
                    Button("Put it back") {
                        Task { for record in live where record.isWaiting { await store.putBack(record) } }
                        dismiss()
                    }
                    Button("Free it now") { Task { await store.freeNow(ids) } }
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .disabled(store.isBusy)
        }
        .padding(24)
    }

    private func explanation(_ waiting: Int64, _ freed: Int64, _ inPhotos: Int64) -> String {
        var parts: [String] = []
        if waiting > 0 { parts.append("It's freed on \(Date.inDays(Cleaner.daysToKeep).dayAndMonth). Until then you can put it back.") }
        if waiting > 0 && freed > 0 { parts.append("\(freed.sizeText) was freed right away.") }
        if waiting == 0 && freed > 0 { parts.append("You now have \(sizeText(store.free)) free.") }
        if inPhotos > 0 { parts.append("Photos keeps \(waiting + freed > 0 ? "\(inPhotos.sizeText) of pictures" : "them") in Recently Deleted for 30 days.") }
        return parts.isEmpty ? "Everything is still where it was." : parts.joined(separator: " ")
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
