import SwiftUI

/// Light effects drawn by Core Animation, so they cost the app almost no processor time.
/// They stop when the window is in the background or when Reduce Motion is on.
struct SeaLight: NSViewRepresentable {
    enum Effect: Equatable {
        /// Soft patches of light wandering over the sea bed.
        case drifting
        /// A glint that passes over these outlines every few seconds. Points start at the top left.
        case glint([[CGPoint]])
    }

    let effect: Effect
    var isMoving: Bool

    func makeNSView(context: Context) -> SeaLightView { SeaLightView() }
    func updateNSView(_ view: SeaLightView, context: Context) { view.show(effect, isMoving: isMoving) }
}

final class SeaLightView: NSView {
    private let stage = CALayer()
    private var effect: SeaLight.Effect?
    private var drawnSize = CGSize.zero
    private var sweeps: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(stage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LowTide builds its views in code") }

    /// Clicks go through to the pieces underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ new: SeaLight.Effect, isMoving: Bool) {
        if new != effect {
            effect = new
            draw()
        }
        if case .drifting = new {
            stage.run(isMoving)
        } else if isMoving && sweeps == nil {
            startSweeps()
        } else if !isMoving {
            sweeps?.cancel()
            sweeps = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        sweeps?.cancel()
        sweeps = nil
    }

    /// One glint now, then another every nine seconds. Nothing is drawn in between.
    private func startSweeps() {
        sweeps = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            while !Task.isCancelled {
                self?.sweep()
                try? await Task.sleep(for: .seconds(9))
            }
        }
    }

    private func sweep() {
        guard let band = stage.sublayers?.first else { return }
        let pass = CABasicAnimation(keyPath: "position.x")
        pass.fromValue = -300
        pass.toValue = bounds.width + 300
        pass.duration = 1.7
        pass.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        band.add(pass, forKey: "sweep")
    }

    override func layout() {
        super.layout()
        guard bounds.size != drawnSize else { return }
        drawnSize = bounds.size
        draw()
    }

    private func draw() {
        guard let effect, bounds.width > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.frame = bounds
        stage.sublayers?.forEach { $0.removeFromSuperlayer() }
        stage.mask = nil
        switch effect {
        case .drifting: drawDrift()
        case .glint(let outlines): drawGlint(over: outlines)
        }
        CATransaction.commit()
    }

    private func drawDrift() {
        let side = max(bounds.width, bounds.height)
        for (index, spot) in [(x: 0.25, y: 0.7, size: 0.75, seconds: 26.0), (x: 0.7, y: 0.35, size: 0.6, seconds: 34.0), (x: 0.5, y: 0.9, size: 0.5, seconds: 21.0)].enumerated() {
            let patch = CAGradientLayer()
            patch.type = .radial
            patch.startPoint = CGPoint(x: 0.5, y: 0.5)
            patch.endPoint = CGPoint(x: 1, y: 1)
            patch.colors = [NSColor.white.withAlphaComponent(0.2).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
            patch.bounds = CGRect(x: 0, y: 0, width: side * spot.size, height: side * spot.size)
            let home = CGPoint(x: bounds.width * spot.x, y: bounds.height * spot.y)
            patch.position = home
            let wander = CAKeyframeAnimation(keyPath: "position")
            wander.path = CGPath(ellipseIn: CGRect(x: home.x - side * 0.14, y: home.y - side * 0.09, width: side * 0.28, height: side * 0.18), transform: nil)
            wander.duration = spot.seconds
            wander.repeatCount = .infinity
            wander.calculationMode = .paced
            wander.timeOffset = Double(index) * 7
            wander.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
            patch.add(wander, forKey: "wander")
            stage.addSublayer(patch)
        }
    }

    private func drawGlint(over outlines: [[CGPoint]]) {
        let path = CGMutablePath()
        for outline in outlines where outline.count > 2 {
            path.addLines(between: outline.map { CGPoint(x: $0.x, y: bounds.height - $0.y) })
            path.closeSubpath()
        }
        let mask = CAShapeLayer()
        mask.path = path
        stage.mask = mask

        let band = CAGradientLayer()
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [0, 0.34, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        band.bounds = CGRect(x: 0, y: 0, width: 190, height: bounds.width + bounds.height)
        band.position = CGPoint(x: -400, y: bounds.midY)
        band.transform = CATransform3DMakeRotation(-0.42, 0, 0, 1)
        stage.addSublayer(band)
    }
}
