import SwiftUI

struct HistoryView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ScrollView {
            SeaHeader(
                hue: Screen.history.hue, symbol: Screen.history.symbol,
                title: freed > 0 ? "\(sizeText(freed)) freed so far" : store.waiting > 0 ? "\(sizeText(store.waiting)) in the Trash" : "Your cleanups",
                detail: store.records.isEmpty ? "What you clean shows up here, and most of it can be put back." : "Put a cleanup back while it's still in the Trash.", level: 0.55
            )
            .padding(16)
            .risesIn(0)
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    if store.records.isEmpty {
                        EmptyNote(title: "No cleanups yet", detail: "Everything LowTide removes is listed here.", symbol: "clock.arrow.circlepath", find: "side-conch")
                            .frame(height: 260).card(padding: 0)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(store.records.enumerated()), id: \.element.id) { index, record in
                                if index > 0 { Rectangle().fill(Tide.hairline).frame(height: 1) }
                                RecordRow(record: record)
                            }
                        }
                        .card(padding: 0)
                    }
                }
                .risesIn(1)
                NeverTouchCard().frame(width: 310).risesIn(2)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
    }

    private var freed: Double {
        store.records.filter { $0.state == .freed }.reduce(0) { $0 + $1.gb }
    }
}

private struct RecordRow: View {
    let record: CleanupRecord
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(record.date.formatted(.dateTime.day().month(.abbreviated)))
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 58, alignment: .leading)
                .help(record.date.formatted(date: .long, time: .shortened))
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title).fontWeight(.semibold)
                Text(parts).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    status
                    if !record.skipped.isEmpty {
                        StatusTag(text: "\(count(record.skipped.count, "item")) left alone", symbol: "hand.raised", color: .secondary).help(store.reasons(record.skipped))
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                Text(record.bytes.sizeText).monospacedDigit().fontWeight(.semibold)
                if record.isWaiting {
                    HStack(spacing: 8) {
                        Button("Free now") { Task { await store.freeNow([record.id]) } }
                        Button("Put back") { Task { await store.putBack(record) } }
                            .buttonStyle(.borderedProminent)
                    }
                    .disabled(store.isBusy)
                }
            }
        }
        .padding(16)
    }

    private var parts: String {
        let text = record.parts.prefix(3).joined(separator: ", ") + (record.parts.count > 3 ? " and \(record.parts.count - 3) more" : "")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    @ViewBuilder private var status: some View {
        switch record.state {
        case .waiting(let until): StatusTag(text: "In the Trash until \(until.dayAndMonth)", symbol: "clock", color: Tide.link)
        case .inPhotos(let until): StatusTag(text: "In Recently Deleted in Photos until \(until.dayAndMonth)", symbol: "photo.stack", color: Tide.link)
        case .freed: StatusTag(text: "Space freed", symbol: "checkmark.circle.fill", color: Tide.good)
        case .putBack: StatusTag(text: "Put back", symbol: "arrow.uturn.backward", color: .secondary)
        }
    }
}

private struct NeverTouchCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle("Never touch")
                Text("LowTide skips these folders, always.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.neverTouch) { folder in
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary).imageScale(.small)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(folder.path).lineLimit(1).truncationMode(.middle)
                        if folder.bytes > 0 { Text(folder.bytes.sizeText).font(.caption).foregroundStyle(.secondary) }
                    }
                    .help(folder.path)
                    Spacer(minLength: 4)
                    Button { store.stopProtecting(folder) } label: { Image(systemName: "minus.circle").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Stop protecting this folder")
                        .accessibilityLabel("Stop protecting \(folder.path)")
                }
            }
            Button { store.addProtectedFolders() } label: { Label("Add a folder", systemImage: "plus") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
