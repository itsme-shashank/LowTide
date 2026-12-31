import SwiftUI

/// The beach at the bottom of the sidebar: a palm that drops a coconut when you click it, shells, and the crab.
struct SidebarBeach: NSViewRepresentable {
    /// How much of the sand is covered with words.
    var words: CGFloat
    /// The crab lives on the Overview, and comes here when you go to another screen.
    var hasCrab: Bool
    var isMoving: Bool
    var isNight: Bool

    func makeNSView(context: Context) -> SidebarBeachView { SidebarBeachView() }
    func updateNSView(_ view: SidebarBeachView, context: Context) { view.show(self) }
}

final class SidebarBeachView: NSView {
    private let sand = Sand(), stage = CALayer()
    private var palm: Palm?
    private var crab: Crab?
    private var things: [String: CALayer] = [:]
    /// Kept here, so that they stay loaded for the other scenes too.
    private var pictures: BeachPictures?
    private var settings: SidebarBeach?
    private var drawn: Drawn?

    /// What the picture depends on. The same again means there's nothing to draw.
    private struct Drawn: Equatable {
        let size: CGSize
        let words: CGFloat
        let isNight: Bool
        let scale: CGFloat
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for part in [sand.layer, stage] { layer?.addSublayer(part) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LowTide builds its views in code") }

    func show(_ new: SidebarBeach) {
        let old = settings
        settings = new
        draw()
        if old?.isMoving != new.isMoving { move(new.isMoving) }
        if let old, old.hasCrab != new.hasCrab { crab?.go(to: new.hasCrab ? home.upperBound - 20 : bounds.width + 50) }
    }

    override func layout() {
        super.layout()
        draw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        draw()
    }

    // MARK: The picture

    private var foot: CGFloat { bounds.width * 0.23 }
    private var home: ClosedRange<CGFloat> { 36...max(37, bounds.width - 38) }

    /// The sand is higher on the left, where the palm stands.
    private func crest(_ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x / max(1, bounds.width) - 0.2) / 0.8))
        return (settings?.words ?? 0) + 42 - 17 * t * t * (3 - 2 * t) + 1.5 * sin(x / 23)
    }

    private func draw() {
        guard let settings, bounds.width > 1 else { return }
        let new = Drawn(size: bounds.size, words: settings.words, isNight: settings.isNight, scale: window?.backingScaleFactor ?? 2)
        guard new != drawn, let pictures = BeachPictures.now(isNight: settings.isNight) else { return }
        let isNew = drawn?.isNight != new.isNight
        drawn = new
        self.pictures = pictures
        withoutAnimation {
            if isNew { build(pictures) }
            place(pictures)
            let shade = palm.flatMap { $0.layer.isHidden ? nil : pictures.palmShade(foot: $0.layer.position, scale: size) }
            sand.spread(width: bounds.width, scale: new.scale, pictures: pictures, shade: shade, crest: crest)
        }
        move(settings.isMoving)
    }

    private let size: CGFloat = 0.8

    private func build(_ pictures: BeachPictures) {
        stage.sublayers?.forEach { $0.removeFromSuperlayer() }
        for (name, scale) in [("side-scallop", 0.72), ("side-star", 0.78), ("side-conch", 0.74)] {
            let thing = pictures.layer(name, scale: scale)
            things[name] = thing
            stage.addSublayer(thing)
        }
        let palm = Palm(pictures, scale: size), crab = Crab(pictures, scale: 0.8)
        stage.addSublayer(palm.layer)
        stage.addSublayer(crab.layer)
        self.palm = palm
        self.crab = crab
    }

    private func place(_ pictures: BeachPictures) {
        guard let settings else { return }
        let trunk = CGPoint(x: foot, y: crest(foot) - 9)
        palm?.layer.position = trunk
        // The palm needs its height, so it stays away in a low window.
        palm?.layer.isHidden = bounds.height < trunk.y + 196
        things["side-scallop"]?.position = CGPoint(x: bounds.width * 0.60, y: crest(bounds.width * 0.60) - 5)
        things["side-star"]?.position = CGPoint(x: bounds.width * 0.86, y: crest(bounds.width * 0.86) - 11)
        things["side-conch"]?.position = CGPoint(x: bounds.width - 32, y: max(16, settings.words - 38))
        let path = settings.words + 7
        crab?.settle(in: home, at: settings.hasCrab ? bounds.width * 0.66 : nil) { _ in path }
        if !settings.hasCrab { crab?.layer.position.x = bounds.width + 50 }
    }

    private func move(_ isMoving: Bool) {
        palm?.layer.run(isMoving)
        crab?.live(isMoving && settings?.hasCrab == true)
    }

    // MARK: Pointer

    override func mouseMoved(with event: NSEvent) { if settings?.hasCrab == true { crab?.notice(convert(event.locationInWindow, from: nil)) } }
    override func mouseExited(with event: NSEvent) { crab?.notice(nil) }

    /// Only the things on the beach can be clicked. Everything else is left to the list above and the words below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        thing(at: convert(point, from: superview)) == nil ? nil : self
    }

    private enum Thing { case crab(Crab), palm(Palm), shell(CALayer) }

    private func thing(at point: CGPoint) -> Thing? {
        if let crab, settings?.hasCrab == true, hypot(crab.place.x - point.x, crab.place.y + 9 - point.y) < 26 { return .crab(crab) }
        if let shell = things.values.first(where: { $0.frame.insetBy(dx: 2, dy: 2).contains(point) }) { return .shell(shell) }
        if let palm, !palm.layer.isHidden, palm.isHit(by: point) { return .palm(palm) }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let settings, settings.isMoving, let thing = thing(at: convert(event.locationInWindow, from: nil)) else { return super.mouseDown(with: event) }
        switch thing {
        case .crab(let crab): crab.poke()
        case .palm(let palm): if let pictures { palm.dropCoconut(on: stage, pictures) { _ in settings.words + 14 } }
        case .shell(let shell): shell.hop()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { BeachTheme.menu }
}
