import SwiftUI

/// What to light up on the map.
enum MapLens: String, CaseIterable, Identifiable {
    case everything = "Everything"
    case forgotten = "Not opened in a year"
    case comesBack = "Comes back by itself"

    var id: Self { self }

    /// For a narrow window.
    var shortName: String {
        switch self {
        case .everything: "All"
        case .forgotten: "Old"
        case .comesBack: "Comes back"
        }
    }

    /// How much of a folder this lens lights up.
    func lit(_ node: StorageNode) -> Double {
        switch self {
        case .everything: node.gb
        case .forgotten: node.forgotten.gb
        case .comesBack: node.comesBack.gb
        }
    }
}

/// One piece of glass on the map. Inner pieces are the next level down, showing through their parent.
struct MapPiece: Identifiable {
    let node: StorageNode
    let pebble: Pebble
    let order: Int
    var parent: StorageNode?
    var parentCentre: CGPoint?

    var id: StorageNode.ID { node.id }
    var isInner: Bool { parent != nil }
}

/// A free place on the sea bed, between the pieces.
nonisolated struct FreeSpot: Hashable {
    let x: CGFloat
    let y: CGFloat
    /// How far it is to the nearest piece or to the edge.
    let room: CGFloat
}

/// Works out where the pieces go, and remembers the answer for each folder and size.
final class MapPlanner {
    private var known: [String: [MapPiece]] = [:]
    private var knownSpots: [String: [FreeSpot]] = [:]

    private func key(_ folder: StorageNode, _ area: CGRect) -> String { "\(folder.id) \(folder.bytes) \(folder.children.count) \(Int(area.width))x\(Int(area.height))" }

    /// The largest places between the pieces, where shells lie with the beach theme.
    func freeSpots(in folder: StorageNode, area: CGRect, bed: CGRect) -> [FreeSpot] {
        let key = key(folder, area)
        if let spots = knownSpots[key] { return spots }
        if knownSpots.count > 24 { knownSpots.removeAll() }
        let spots = Self.freeSpots(between: pieces(in: folder, area: area).filter { !$0.isInner }.map(\.pebble), in: bed)
        knownSpots[key] = spots
        return spots
    }

    /// Looks at the whole bed in steps, and takes the roomiest places that are far enough from each other.
    nonisolated static func freeSpots(between pebbles: [Pebble], in bed: CGRect, atMost: Int = 7) -> [FreeSpot] {
        let outlines = pebbles.map { (pebble: $0, reach: $0.reach, edge: $0.points()) }
        var all: [FreeSpot] = []
        for y in stride(from: bed.minY + 12, to: bed.maxY - 10, by: 8) {
            for x in stride(from: bed.minX + 12, to: bed.maxX - 10, by: 8) {
                var room = min(x - bed.minX, bed.maxX - x, y - bed.minY, bed.maxY - y)
                for (pebble, reach, edge) in outlines {
                    let far = hypot(x - pebble.centre.x, y - pebble.centre.y)
                    // Too far away to be the nearest one.
                    guard far - reach < room else { continue }
                    let step = (atan2(y - pebble.centre.y, x - pebble.centre.x) / (2 * .pi) + 1) * Double(Pebble.directions)
                    guard far > pebble.radii[Int(step.rounded()) % Pebble.directions] else { room = 0; break }
                    room = edge.reduce(room) { min($0, hypot(x - $1.x, y - $1.y)) }
                    if room < 9 { break }
                }
                if room >= 9 { all.append(FreeSpot(x: x, y: y, room: room)) }
            }
        }
        var spots: [FreeSpot] = []
        for spot in all.sorted(by: { ($0.room, $0.x, $0.y) > ($1.room, $1.x, $1.y) }) where spots.count < atMost {
            if spots.allSatisfy({ hypot($0.x - spot.x, $0.y - spot.y) > 96 }) { spots.append(spot) }
        }
        // All the way round, so that neighbours come one after the other.
        return spots.sorted { atan2($0.y - bed.midY, $0.x - bed.midX) < atan2($1.y - bed.midY, $1.x - bed.midX) }
    }

    func pieces(in folder: StorageNode, area: CGRect) -> [MapPiece] {
        guard area.width > 60, area.height > 60 else { return [] }
        let key = key(folder, area)
        if let pieces = known[key] { return pieces }
        if known.count > 24 { known.removeAll() }

        var outer: [MapPiece] = [], inner: [MapPiece] = []
        // Crumbs would only be dots, so they stay in the list next to the map.
        func large(_ nodes: [StorageNode], _ share: Double) -> [StorageNode] {
            let whole = Double(nodes.reduce(0) { $0 + $1.bytes })
            return nodes.filter { Double($0.bytes) >= whole * share }.sorted { $0.bytes > $1.bytes }
        }
        let children = large(folder.children, 0.0008)
        let cells = PebbleLayout.split(children.map(\.gb), in: PebbleLayout.softRectangle(area))
        for (order, (node, cell)) in zip(children, cells).enumerated() {
            guard let pebble = Pebble(cell: cell, gap: 3.5, roundness: 8) else { continue }
            outer.append(MapPiece(node: node, pebble: pebble, order: order))
            let below = large(node.children, 0.004)
            for (index, (child, cell)) in zip(below, PebbleLayout.split(below.map(\.gb), in: pebble.points(scale: 0.95))).enumerated() {
                guard let small = Pebble(cell: cell, gap: 2, roundness: 6) else { continue }
                inner.append(MapPiece(node: child, pebble: small, order: index, parent: node, parentCentre: pebble.centre))
            }
        }
        known[key] = outer + inner
        return outer + inner
    }
}

/// The disk as pieces of sea glass. A bigger piece is a bigger folder, and its area matches its size.
struct StorageMap: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.isStill) private var isStill
    @Environment(\.isAwake) private var isAwake
    @Environment(\.hasBeach) private var hasBeach
    @State private var path: [StorageNode] = []
    @State private var hovered: StorageNode?
    @State private var pinned: StorageNode?
    @State private var lens = MapLens.everything
    @State private var isShown = false
    @State private var pointer = CGPoint.zero
    @State private var planner = MapPlanner()

    /// Opens on the whole disk, or straight inside a folder.
    init(path: [StorageNode] = [], lens: MapLens = .everything, pinned: StorageNode? = nil) {
        _path = State(initialValue: path)
        _lens = State(initialValue: lens)
        _pinned = State(initialValue: pinned)
    }

    private var focus: StorageNode? { hovered ?? pinned }

    var body: some View {
        if let disk = store.disk {
            let folder = path.last ?? disk
            HStack(spacing: 0) {
                GeometryReader { geo in canvas(folder, disk, geo.size) }
                    .clipShape(.rect(cornerRadius: 24, style: .continuous))
                    .padding(16)
                MapInspector(node: focus, folder: folder, disk: disk, lens: lens, open: open)
                    .frame(width: 304)
            }
            .onAppear { isShown = true }
            .onChange(of: disk) { follow(disk) }
        } else {
            NeedsScan(title: "See what fills your disk", screen: .storage)
        }
    }

    /// After a new scan, stays in the same folder as long as it's still there.
    private func follow(_ disk: StorageNode) {
        var new: [StorageNode] = [], current = disk
        for old in path {
            guard let next = current.children.first(where: { $0.id == old.id && $0.canOpen }) else { break }
            current = store.openPiece(next)
            new.append(current)
        }
        withAnimation(Motion.settle) {
            path = new
            hovered = nil
            pinned = pinned.flatMap { old in current.children.first { $0.id == old.id } }
        }
    }

    // MARK: The glass

    private func canvas(_ folder: StorageNode, _ disk: StorageNode, _ size: CGSize) -> some View {
        let area = CGRect(x: 14, y: 58, width: size.width - 28, height: size.height - 70), pieces = planner.pieces(in: folder, area: area)
        let hasLight = !reduceMotion && !isStill
        let isMoving = hasLight && isAwake && activeState != .inactive
        return ZStack(alignment: .topLeading) {
            SeaBed(hasLight: hasLight, isMoving: isMoving)
                .contentShape(.rect)
                .onTapGesture { goUp() }
            if hasBeach {
                // Nothing lies below the controls at the top.
                Shells(spots: planner.freeSpots(in: folder, area: area, bed: CGRect(x: 0, y: 54, width: size.width, height: size.height - 54)), seed: folder.name.count)
                    .id(folder.id)
                    .transition(.opacity)
            }
            ForEach(pieces) { piece in
                let owner = piece.parent ?? piece.node
                let isLifted = focus?.id == owner.id
                PieceView(piece: piece, lens: lens, isLifted: isLifted, isFaded: focus != nil && !isLifted, isTrashed: store.trashed[piece.id] != nil)
                    .scaleEffect(isShown || isStill ? 1 : 0.2)
                    .opacity(isShown || isStill ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.68).delay(Double(piece.order) * 0.05), value: isShown)
                    .position(place(piece, isLifted: isLifted))
                    .zIndex((isLifted ? 2 : 0) + (piece.isInner ? 1 : 0))
                    .transition(reduceMotion ? .opacity : .scale(scale: piece.isInner ? 0.6 : 1.25).combined(with: .opacity))
                    .allowsHitTesting(!piece.isInner)
                    .onHover { isInside in
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                            if isInside { hovered = piece.node } else if hovered?.id == piece.id { hovered = nil }
                        }
                    }
                    .onTapGesture { open(piece.node) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(piece.node.name), \(sizeText(piece.node.gb))")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open(piece.node) }
                    .accessibilityHidden(piece.isInner)
            }
            if hasLight {
                SeaLight(effect: .glint(pieces.filter { !$0.isInner }.map { $0.pebble.points() }), isMoving: isMoving)
                    .allowsHitTesting(false)
                    .zIndex(4)
            }
            HStack(spacing: 10) {
                trail(disk)
                Spacer(minLength: 8)
                LensPicker(lens: $lens, folder: folder)
            }
            .padding(12)
            .zIndex(5)
        }
        .onContinuousHover { phase in
            guard !reduceMotion, case .active(let point) = phase else { return }
            withAnimation(.interactiveSpring(response: 0.5, dampingFraction: 0.8)) {
                pointer = CGPoint(x: point.x / size.width * 2 - 1, y: point.y / size.height * 2 - 1)
            }
        }
    }

    /// Pieces drift a little with the pointer, as if they were floating. Inner pieces stay with their parent.
    private func place(_ piece: MapPiece, isLifted: Bool) -> CGPoint {
        let name = piece.parent?.id ?? piece.id
        let depth = 3 + Double(name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5) * 1.6
        var point = piece.pebble.centre
        if isLifted, let home = piece.parentCentre {
            point = CGPoint(x: home.x + (point.x - home.x) * PieceView.lift, y: home.y + (point.y - home.y) * PieceView.lift)
        }
        return CGPoint(x: point.x - pointer.x * depth, y: point.y - pointer.y * depth)
    }

    // MARK: Getting around

    private func trail(_ disk: StorageNode) -> some View {
        HStack(spacing: 7) {
            if !path.isEmpty {
                Button { goUp() } label: { Image(systemName: "chevron.left").fontWeight(.semibold) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
            }
            // A long way down, only the start and the last two folders fit.
            let all = Array(([disk] + path).enumerated()), shown = all.count > 4 ? [all[0]] + all.suffix(2) : all
            ForEach(shown, id: \.element.id) { depth, node in
                if depth > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                if all.count > 4 && depth == all.count - 2 {
                    Text("…").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                Button { dive { path = Array(path.prefix(depth)) } } label: { Text(node.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 170).fixedSize(horizontal: true, vertical: false) }
                    .buttonStyle(.plain)
                    .fontWeight(depth == path.count ? .semibold : .regular)
                    .foregroundStyle(depth == path.count ? .primary : .secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .floatingGlass()
    }

    private func open(_ node: StorageNode) {
        if node.canOpen {
            let opened = store.openPiece(node)
            dive { path.append(opened) }
        } else {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) { pinned = pinned?.id == node.id ? nil : node }
        }
    }

    private func goUp() {
        if pinned != nil {
            withAnimation(Motion.settle) { pinned = nil }
        } else if !path.isEmpty {
            dive { path.removeLast() }
        }
    }

    private func dive(_ change: () -> Void) {
        hovered = nil
        pinned = nil
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.62, dampingFraction: 0.8), change)
    }
}

// MARK: - One piece

private struct PieceView: View {
    static let lift = 1.045

    let piece: MapPiece
    let lens: MapLens
    let isLifted: Bool
    let isFaded: Bool
    let isTrashed: Bool

    var body: some View {
        let outline = PebbleShape(radii: Radii(values: piece.pebble.radii))
        let size = piece.pebble.reach * 2
        let lit = lens.lit(piece.node)
        let isLensOn = lens != .everything
        let isDark = isLensOn && (!piece.node.children.isEmpty || lit <= 0)
        // A folder that is only partly lit glows only partly.
        let glowing = isLensOn ? lit / max(piece.node.gb, 0.01) : 0
        let hue = piece.node.hue
        let showsLabel = piece.isInner ? glowing > 0 : !(isDark && lit > 0)

        // The same layers are used for inner and outer pieces, so one can melt into the other.
        ZStack {
            SeaGlass(outline: outline, hue: hue)
                .saturation(isDark ? 0.45 : 1)
                .brightness(isDark ? -0.1 : 0)
                .opacity(piece.isInner ? 0 : 1)
            outline
                .fill(.white.opacity(0.07 + Double((piece.order * 2) % 5) * 0.045))
                .opacity(piece.isInner ? 1 : 0)
            outline
                .fill(glow)
                .opacity(piece.isInner && glowing > 0 ? 0.3 + glowing * 0.7 : 0)
            outline
                .stroke(.white.opacity(glowing > 0 ? 0.9 : 0.2), lineWidth: glowing > 0 ? 1.5 : 0.75)
                .opacity(piece.isInner ? 1 : 0)
            PieceLabel(
                node: piece.node, room: piece.pebble.core, amount: isLensOn ? lit : piece.node.gb,
                ink: piece.isInner ? (glowing > 0.5 ? Hue.amber.ink : .white) : hue.ink, isTrashed: isTrashed
            )
            .opacity(showsLabel ? (isDark && !piece.isInner ? 0.5 : 1) : 0)
        }
        .frame(width: size, height: size)
        .contentShape(outline)
        .compositingGroup()
        .shadow(color: hue.deep.opacity(piece.isInner ? 0 : isLifted ? 0.6 : 0.4), radius: isLifted ? 22 : 9, y: isLifted ? 14 : 5)
        .scaleEffect(isLifted ? Self.lift : 1)
        .saturation(isFaded ? 0.75 : 1)
        .opacity(isTrashed ? 0.35 : isFaded ? 0.8 : 1)
    }

    private var glow: LinearGradient {
        let colors = lens == .forgotten ? [Hue.amber.light, Hue.amber.base] : [Hue.kelp.light, Color(nsColor: NSColor(hex: 0x7CC457))]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct PieceLabel: View {
    let node: StorageNode
    let room: Double
    let amount: Double
    let ink: Color
    let isTrashed: Bool

    var body: some View {
        VStack(spacing: room > 64 ? 5 : 2) {
            if room > 20 && amount > 0 || room > 33 {
                Image(systemName: node.symbol)
                    .font(.system(size: min(max(room * 0.34, 13), 40), weight: .medium))
                    .frame(height: min(max(room * 0.38, 15), 44))
            }
            if room > 33 {
                Text(node.name)
                    .font(.system(size: min(max(room * 0.165, 11), 18), weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if amount > 0 {
                    Text(isTrashed ? "In the Trash" : sizeText(amount))
                        .font(.system(size: min(max(room * 0.2, 11), 25), weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: amount))
                }
            }
        }
        .foregroundStyle(ink)
        .shadow(color: .black.opacity(ink == .white ? 0.3 : 0), radius: 1.5, y: 1)
        .frame(width: max(20, room * 1.78))
        .minimumScaleFactor(0.85)
    }
}

/// Shallow water over sand by day, deep water by night.
private struct SeaBed: View {
    let hasLight: Bool
    let isMoving: Bool
    @Environment(\.hasBeach) private var hasBeach
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            let colors = Gradient(colors: [Color(light: 0xCDEBF3, dark: 0x0C2B3D), Color(light: 0xE6F1EC, dark: 0x0A1E2C), Color(light: 0xF6E9D2, dark: 0x0B151E)])
            if hasBeach, let ripples = BeachPictures.now(isNight: colorScheme == .dark)?.bed {
                Canvas { context, size in
                    let all = Path(CGRect(origin: .zero, size: size))
                    context.fill(all, with: .linearGradient(colors, startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                    context.blendMode = .hardLight
                    context.opacity = colorScheme == .dark ? 0.6 : 1
                    context.fill(all, with: .tiledImage(Image(decorative: ripples, scale: 2)))
                }
            } else {
                LinearGradient(gradient: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if hasLight { SeaLight(effect: .drifting, isMoving: isMoving) }
        }
        .accessibilityHidden(true)
    }
}

/// Shells and starfish on the sea bed. They stay where they are while the glass floats above them.
struct Shells: View {
    let spots: [FreeSpot]
    let seed: Int
    @Environment(\.colorScheme) private var colorScheme

    /// Similar ones are far apart.
    static let names = ["above-star", "above-scallop", "above-conch", "above-half", "above-violet", "above-gold", "above-snail", "above-turret"]

    var body: some View {
        ZStack {
            ForEach(Array(spots.enumerated()), id: \.offset) { index, spot in
                // A shell may slip a little under the glass.
                Find(name: Self.names[(index + seed) % Self.names.count], size: min(46, spot.room * 2.3))
                    .position(x: spot.x, y: spot.y)
            }
        }
        .opacity(colorScheme == .dark ? 0.75 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Chooses what lights up, and shows how much that is.
private struct LensPicker: View {
    @Binding var lens: MapLens
    let folder: StorageNode
    @Namespace private var pill

    var body: some View {
        ViewThatFits(in: .horizontal) {
            choices(isShort: false)
            choices(isShort: true)
        }
        .padding(4)
        .floatingGlass()
    }

    private func choices(isShort: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(MapLens.allCases) { choice in
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) { lens = choice }
                } label: {
                    HStack(spacing: 6) {
                        if choice != .everything {
                            Circle().fill(choice == .forgotten ? Hue.amber.base : Hue.kelp.light).frame(width: 8, height: 8)
                        }
                        Text(isShort ? choice.shortName : choice.rawValue)
                        if choice == lens && choice != .everything {
                            Text(sizeText(choice.lit(folder))).fontWeight(.semibold).monospacedDigit()
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background {
                        if choice == lens { Capsule().fill(.primary.opacity(0.12)).matchedGeometryEffect(id: "pill", in: pill) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(choice.rawValue)
                .accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(choice == lens ? .isSelected : [])
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Side panel

/// Explains the piece under the pointer, or lists what's in the folder.
struct MapInspector: View {
    let node: StorageNode?
    let folder: StorageNode
    let disk: StorageNode
    let lens: MapLens
    let open: (StorageNode) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.isStill) private var isStill

    private var isTop: Bool { node == nil && folder.id == disk.id }

    var body: some View {
        if isStill { details } else { ScrollView { details }.scrollIndicators(.never) }
    }

    private var details: some View {
        let shown = node ?? folder
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 13) {
                GlassTile(symbol: shown.symbol, hue: shown.hue, size: 54)
                VStack(alignment: .leading, spacing: 1) {
                    Text(shown.name).font(.headline).lineLimit(2)
                    Text(sizeText(shown.gb)).font(.system(size: 27, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: shown.gb))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                MeterBar(value: shown.gb / max(disk.gb, 0.001), color: shown.hue.action)
                Text("\((shown.gb / max(disk.gb, 0.001)).formatted(.percent.precision(.fractionLength(0...1)))) of used space")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !isTop && !shown.what.isEmpty { note("What it is", shown.what) }
            // Pointing at a folder shows what's inside. Its buttons appear once you're in it, or for a single file.
            if !shown.canOpen || node == nil && !isTop {
                if !shown.after.isEmpty { note(shown.action == .trash ? "If you remove it" : "Good to know", shown.after) }
                actions(shown)
            }
            if !shown.children.isEmpty { inside(shown) }
            if isTop {
                let extra = store.space.occupied - store.space.used
                if extra >= 1_000_000_000 {
                    Text("Finder counts \(extra.sizeText) less, because macOS clears that much by itself when space runs low.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text("Point at a piece to see what it is. Click to dive in, and click the water to come back up.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 22).padding(.leading, 6).padding(.trailing, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: shown.id)
    }

    private func inside(_ shown: StorageNode) -> some View {
        let children = shown.children.filter { lens.lit($0) > 0 }.sorted { lens.lit($0) > lens.lit($1) }
        let largest = children.first.map(lens.lit) ?? 1
        return VStack(alignment: .leading, spacing: 3) {
            Text(lens == .everything ? "Inside" : "\(lens.rawValue), \(sizeText(lens.lit(shown)))").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 3)
            ForEach(children) { child in
                Button { open(child) } label: {
                    HStack(spacing: 10) {
                        GlassTile(symbol: child.symbol, hue: child.hue, size: 26)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(child.name).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(sizeText(lens.lit(child))).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            MeterBar(value: lens.lit(child) / largest, color: child.hue.action)
                        }
                    }
                    .padding(.vertical, 5)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .id(shown.id)
        .transition(.opacity)
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actions(_ shown: StorageNode) -> some View {
        let isTrashed = store.trashed[shown.id] != nil
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                // A folder you can only look into has nothing to promise.
                if shown.path != nil && !(shown.canOpen && [.nothing, .apps, .developer].contains(shown.action)) { SafetyTag(safety: shown.safety) }
                if shown.forgotten > 0 && shown.forgotten >= shown.bytes * 9 / 10 { StatusTag(text: "Not opened in over a year", symbol: "clock.badge.exclamationmark", color: Hue.amber.action) }
            }
            switch shown.action {
            case .trash:
                button(isTrashed ? "In the Trash" : "Move to Trash") { Task { await store.trash(shown) } }.disabled(isTrashed || store.isBusy)
            case .cleanup: button("Open Cleanup") { store.screen = .cleanup }
            case .developer: button("Open Developer and AI") { store.screen = .developer }
            case .apps: button("Open Apps") { store.screen = .apps }
            case .access: button("Give access") { store.sheet = .access }
            case .nothing: EmptyView()
            }
            if let path = shown.path {
                Button { ThisMac.showInFinder([path]) } label: { Text("Show in Finder").frame(maxWidth: .infinity) }.disabled(isTrashed)
            }
        }
        .controlSize(.large)
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
    }
}
