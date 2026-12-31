import SwiftUI

/// The moving water, drawn with Core Animation so the waves cost the app almost no processor time.
struct WaterSurface: NSViewRepresentable {
    var level: Double
    var waitingLevel: Double
    var waveHeight: Double
    var waveLength: Double
    var isMoving: Bool
    /// Passed in so the colours update when the system switches between light and dark.
    var colorScheme: ColorScheme
    var hue: Hue?
    var bubbles = 0.0
    var beach: SeaBeach?

    func makeNSView(context: Context) -> WaterView { WaterView() }

    func updateNSView(_ view: WaterView, context: Context) {
        let environment = context.environment
        view.configure(self)
        view.setColors(
            top: (hue?.base ?? Tide.waterTop).resolve(in: environment),
            bottom: (hue?.deep ?? Tide.waterBottom).resolve(in: environment),
            back: (hue.map { $0.light.opacity(0.35) } ?? Tide.waterBack.opacity(0.55)).resolve(in: environment).cgColor
        )
    }
}

final class WaterView: NSView {
    /// The still body of water. Only the two thin crests on top of it move, which keeps drawing cheap.
    private let deep = CAGradientLayer()
    private let crest = CAShapeLayer()
    private let back = CAShapeLayer()
    private let bubbles = CAEmitterLayer()
    /// With the beach theme, the water comes in two parts with the beach in between. This is the front one, and it's see-through.
    private let veil = CAGradientLayer()
    private let veilCrest = CAShapeLayer()
    private let foam = CAShapeLayer()
    private var shore: Shore?
    private var settings: WaterSurface?
    private var drawnSize = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for body in [deep, veil] {
            body.startPoint = CGPoint(x: 0.5, y: 1)
            body.endPoint = CGPoint(x: 0.5, y: 0)
            body.anchorPoint = CGPoint(x: 0, y: 1)
        }
        for part in [back, deep, crest, veil, veilCrest, foam, bubbles] { layer?.addSublayer(part) }
        foam.fillColor = nil
        foam.lineWidth = 1.5
        prepareBubbles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LowTide builds its views in code") }

    func setColors(top: Color.Resolved, bottom: Color.Resolved, back: CGColor) {
        let hasBeach = settings?.beach != nil, plain: [Float] = [1, 1, 1]
        // Shallow water lets more light through than deep water.
        let top = Self.parts(of: top, front: hasSand ? Self.shallowTint : plain, cover: hasBeach ? 0.56 : 0)
        let bottom = Self.parts(of: bottom, front: hasSand ? Self.deepTint : plain, cover: hasBeach ? 0.68 : 0)
        withoutAnimation {
            deep.colors = [top.behind, bottom.behind]
            crest.fillColor = top.behind
            veil.colors = [top.front, bottom.front]
            veilCrest.fillColor = top.front
            self.back.fillColor = back
            foam.strokeColor = CGColor(gray: 1, alpha: isNight ? 0.28 : 0.6)
        }
    }

    /// Water over sand is more turquoise than open water: less red, and more green and blue.
    static let shallowTint: [Float] = [0.65, 1.34, 1.14], deepTint: [Float] = [0.7, 1.45, 1.36]

    /// Splits a colour in two that look like the first one again when they're on top of each other.
    /// Only what's in between gets the tint.
    /// - Parameters:
    ///   - front: how much of the red, green and blue the front part has.
    ///   - cover: how much the front part hides, from 0 to 1.
    static func parts(of color: Color.Resolved, front: [Float], cover: Float) -> (front: CGColor, behind: CGColor) {
        let whole = [color.red, color.green, color.blue], share = max(cover, 0.01)
        // Not more than what the part behind can make up for.
        let tint = zip(whole, front).map { min(max($0 * $1, ($0 - 1 + share) / share), $0 / share) }
        let rest = zip(whole, tint).map { min(1, max(0, ($0 - $1 * cover) / (1 - cover))) }
        func mix(_ parts: [Float], _ alpha: Float) -> CGColor { Color.Resolved(red: parts[0], green: parts[1], blue: parts[2], opacity: alpha).cgColor }
        return (mix(tint, cover), mix(rest, 1))
    }

    func configure(_ new: WaterSurface) {
        let old = settings, isThemeNew = (old?.beach == nil) != (new.beach == nil)
        settings = new
        if old != nil && isThemeNew {
            let fade = CATransition()
            fade.duration = 0.5
            layer?.add(fade, forKey: "theme")
            // The parts of the water meet somewhere else now.
            drawWaves()
        }
        // Before the water moves, so that a new coconut starts at the old level and goes along.
        if old?.beach != new.beach || old?.colorScheme != new.colorScheme || shore?.fits(surface) == false { drawShore() }
        if old?.level != new.level || old?.waitingLevel != new.waitingLevel || isThemeNew { moveToLevel(animated: old != nil && new.isMoving) }
        if old?.bubbles != new.bubbles { bubbles.setValue(new.bubbles, forKeyPath: "emitterCells.bubble.birthRate") }
        if old?.isMoving != new.isMoving { setMoving(new.isMoving) }
    }

    override func layout() {
        super.layout()
        guard bounds.size != drawnSize else { return }
        drawnSize = bounds.size
        drawWaves()
        moveToLevel(animated: false)
        drawShore()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        withoutAnimation { [back, crest, deep, veil, veilCrest, foam].forEach { $0.contentsScale = scale } }
        drawShore()
    }

    // MARK: Drawing

    /// Each wave is one wavelength wider than the view, so it can slide sideways forever without a seam.
    private func drawWaves() {
        guard let settings, bounds.width > 0 else { return }
        withoutAnimation {
            deep.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
            veil.bounds = deep.bounds
            // Deep enough to overlap the still water below, and no deeper.
            let bottom = -settings.waveHeight * 6 - 4
            shape(back, height: settings.waveHeight * 1.3, length: settings.waveLength * 1.3, phase: 2, seconds: 21, bottom: bottom)
            shape(crest, height: settings.waveHeight, length: settings.waveLength, phase: 0, seconds: 14, bottom: bottom)
            // The two parts of the veil only touch, because it would be darker where they overlap.
            shape(veilCrest, height: settings.waveHeight, length: settings.waveLength, phase: 0, seconds: 14, bottom: -depthOfCrest)
            shape(foam, height: settings.waveHeight, length: settings.waveLength, phase: 0, seconds: 14, bottom: nil)
        }
    }

    /// How high the water stands.
    private var surface: Double { whole(bounds.height * (settings?.level ?? 0)) }
    /// How far the still water starts below the surface.
    private var depthOfCrest: Double { whole((settings?.waveHeight ?? 0) * 1.6) }
    /// With a beach, the parts of the water are on whole points, so that they meet without a seam.
    private func whole(_ y: Double) -> Double { settings?.beach == nil ? y : y.rounded() }

    /// - Parameter bottom: where the shape ends, or nil for only the line on top.
    private func shape(_ layer: CAShapeLayer, height: Double, length: Double, phase: Double, seconds: Double, bottom: Double?) {
        let end = bounds.width + length
        let line = stride(from: 0, through: end + 4, by: max(1, length / 60)).map { x in
            let t = x / length * 2 * .pi + phase
            return CGPoint(x: x, y: height * (sin(t) + 0.4 * sin(2 * t + 1)))
        }
        let path = CGMutablePath()
        if let bottom {
            path.addLines(between: [CGPoint(x: 0, y: bottom)] + line + [CGPoint(x: end + 4, y: bottom)])
            path.closeSubpath()
        } else {
            path.addLines(between: line)
        }
        layer.path = path

        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = 0
        slide.toValue = -length
        slide.duration = seconds
        slide.repeatCount = .infinity
        // Goes on from where the wave is, so nothing jumps when it's drawn again.
        slide.timeOffset = -(layer.presentation()?.position.x ?? 0) / length * seconds
        // Slow water looks just as smooth at a lower rate, and costs far less to draw.
        slide.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
        layer.add(slide, forKey: "slide")
    }

    private func moveToLevel(animated: Bool) {
        guard let settings, bounds.height > 0 else { return }
        let surface = surface
        let behind = bounds.height * (max(settings.waitingLevel, settings.level) + 0.02)
        withoutAnimation {
            // Bubbles stop at the surface, because their layer ends there.
            bubbles.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, surface - settings.waveHeight))
            bubbles.emitterPosition = CGPoint(x: bounds.midX, y: -6)
            bubbles.emitterSize = CGSize(width: bounds.width, height: 0)
            // Just long enough to reach the surface, so nothing is drawn for bubbles nobody can see.
            bubbles.setValue(min(7, max(1.5, surface / 38)), forKeyPath: "emitterCells.bubble.lifetime")
            let body = surface - depthOfCrest
            for (layer, y) in [(crest, surface), (back, behind), (deep, body), (veilCrest, surface), (foam, surface), (veil, body)] + (shore.map { [($0.float, surface)] } ?? []) as [(CALayer, Double)] {
                if animated {
                    let drop = CASpringAnimation(perceptualDuration: 1.4, bounce: 0.15)
                    drop.keyPath = "position.y"
                    drop.fromValue = layer.presentation()?.position.y ?? layer.position.y
                    drop.toValue = y
                    drop.duration = drop.settlingDuration
                    layer.add(drop, forKey: "level")
                }
                layer.position.y = y
            }
        }
    }

    /// Freezes the waves in place, and lets them carry on from the same spot.
    private func setMoving(_ isMoving: Bool) {
        for layer in [back, crest, veilCrest, foam, bubbles] as [CALayer] { layer.run(isMoving) }
        shore?.move(isMoving)
    }

    // MARK: The beach

    /// Scenes in the colour of a section stay bright in dark mode.
    private var isNight: Bool { settings?.colorScheme == .dark && settings?.hue == nil }
    private var hasSand: Bool { settings?.beach.map { $0.ground != .water } ?? false }

    /// Draws the sand and what's on it again, when its size or its looks change. The shore stays where it is while the water moves.
    private func drawShore() {
        guard let settings, bounds.width > 1 else { return }
        for part in [veil, veilCrest] { part.isHidden = settings.beach == nil }
        foam.isHidden = !hasSand
        // The crab on the sand watches the pointer.
        if !hasSand {
            trackingAreas.forEach(removeTrackingArea)
        } else if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        guard let beach = settings.beach, let pictures = BeachPictures.now(isNight: isNight) else {
            shore?.layer.removeFromSuperlayer()
            shore = nil
            return
        }
        withoutAnimation {
            shore?.layer.removeFromSuperlayer()
            let shore = Shore(pictures)
            shore.draw(beach, size: bounds.size, level: surface, waveHeight: settings.waveHeight, waveLength: settings.waveLength, slid: -(crest.presentation()?.position.x ?? 0), scale: window?.backingScaleFactor ?? 2)
            shore.float.position.y = crest.position.y
            layer?.insertSublayer(shore.layer, below: veil)
            self.shore = shore
            shore.move(settings.isMoving)
        }
    }

    override func mouseMoved(with event: NSEvent) { shore?.notice(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { shore?.notice(nil) }

    /// Clicks go through the water, unless there's something on the beach.
    override func hitTest(_ point: NSPoint) -> NSView? { shore?.isHit(by: convert(point, from: superview)) == true ? self : nil }
    override func mouseDown(with event: NSEvent) { shore?.click(at: convert(event.locationInWindow, from: nil)) }
    override func menu(for event: NSEvent) -> NSMenu? { shore == nil ? nil : BeachTheme.menu }

    // MARK: Bubbles

    private func prepareBubbles() {
        let bubble = CAEmitterCell()
        bubble.name = "bubble"
        bubble.contents = Self.bubbleImage
        bubble.color = NSColor.white.withAlphaComponent(0.6).cgColor
        bubble.birthRate = 0
        bubble.lifetime = 6
        bubble.velocity = 36
        bubble.velocityRange = 22
        bubble.yAcceleration = 5
        bubble.emissionLongitude = .pi / 2
        bubble.emissionRange = 0.35
        bubble.scale = 0.3
        bubble.scaleRange = 0.22
        bubbles.emitterShape = .line
        bubbles.masksToBounds = true
        bubbles.emitterCells = [bubble]
    }

    private static let bubbleImage: CGImage? = {
        let side = 48
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let ring = CGRect(x: 4, y: 4, width: 40, height: 40)
        context.setFillColor(CGColor(gray: 1, alpha: 0.14))
        context.fillEllipse(in: ring)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        context.setLineWidth(2.5)
        context.strokeEllipse(in: ring)
        context.setFillColor(CGColor(gray: 1, alpha: 0.85))
        context.fillEllipse(in: CGRect(x: 13, y: 27, width: 8, height: 8))
        return context.makeImage()
    }()
}
