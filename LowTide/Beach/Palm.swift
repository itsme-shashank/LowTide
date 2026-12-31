import AppKit

/// A coconut palm. Its leaves sway one by one, and its coconuts can fall.
final class Palm {
    /// The foot of the trunk is at this layer's position.
    let layer = CALayer()
    private let scale: CGFloat
    private var nuts: [(layer: CALayer, isRipe: Bool)] = []

    init(_ pictures: BeachPictures, scale: CGFloat) {
        self.scale = scale
        var dice = Dice(seed: 5)
        for part in pictures.all {
            guard let at = part.at else { continue }
            let piece = pictures.layer(part.name, scale: scale)
            piece.position = CGPoint(x: at[0] / 2 * scale, y: -at[1] / 2 * scale)
            layer.addSublayer(piece)
            if part.name.contains("nut") { nuts.append((piece, true)) }
            if part.name.contains("frond") { sway(piece, by: 0.022 + 0.026 * dice.roll(), seconds: 2.3 + 1.9 * dice.roll(), from: dice.roll()) }
        }
        sway(layer, by: 0.007, seconds: 4.4, from: 0)
    }

    private func sway(_ layer: CALayer, by angle: Double, seconds: Double, from start: Double) {
        let sway = CABasicAnimation(keyPath: "transform.rotation.z")
        sway.fromValue = -angle
        sway.toValue = angle
        sway.duration = seconds
        sway.autoreverses = true
        sway.repeatCount = .infinity
        sway.timeOffset = start * seconds * 2
        sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sway.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
        layer.add(sway, forKey: "sway")
    }

    /// True on the leaves and on the trunk.
    func isHit(by point: CGPoint) -> Bool {
        let foot = layer.position, crown = CGPoint(x: foot.x + 58 * scale, y: foot.y + 160 * scale)
        return hypot((crown.x - point.x) / 1.15, crown.y - point.y) < 78 * scale || abs(point.x - foot.x - 8 * scale) < 17 * scale && point.y > foot.y && point.y < crown.y
    }

    /// Shakes the palm. Returns where a coconut comes off, seen from the foot of the trunk, or nil when none is ripe.
    private func shake() -> CGPoint? {
        let shake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        shake.values = [0, 0.03, -0.024, 0.017, -0.011, 0.006, 0]
        shake.duration = 0.75
        shake.isAdditive = true
        layer.add(shake, forKey: "shake")
        guard let index = nuts.indices.filter({ nuts[$0].isRipe }).randomElement() else { return nil }
        let nut = nuts[index].layer
        nuts[index].isRipe = false
        // A new one grows in its place.
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [0, 0, 1]
        grow.keyTimes = [0, 0.4, 1]
        grow.duration = 20
        nut.add(grow, forKey: "grow")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.nuts[index].isRipe = true
        }
        return CGPoint(x: nut.position.x, y: nut.position.y - nut.bounds.height / 2)
    }

    /// A coconut comes off, falls on the sand, rolls a little and is gone a while later.
    /// - Parameter ground: how high the sand is at a place.
    func dropCoconut(on stage: CALayer, _ pictures: BeachPictures, ground: (CGFloat) -> CGFloat) {
        guard let from = shake() else { return }
        let turns = (0..<12).compactMap { pictures.image("nut-" + ($0 < 10 ? "0" : "") + "\($0)") }
        let nut = CALayer(), side = 21 * scale * 84 / 68, start = CGPoint(x: layer.position.x + from.x, y: layer.position.y + from.y)
        let x = start.x + .random(in: 18...44) * scale, end = CGPoint(x: x, y: ground(x) + side * 0.34)
        nut.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        nut.contents = turns.first
        nut.position = end
        stage.addSublayer(nut)

        // It falls faster and faster, bounces twice, and rolls on while it bounces.
        let drop = 0.42, all = 1.5, high = start.y - end.y
        let way = CAKeyframeAnimation(keyPath: "position"), roll = CAKeyframeAnimation(keyPath: "contents")
        way.values = stride(from: 0.0, through: all, by: all / 45).map { t in
            let past = t - drop, rolled = past < 0 ? 0 : 1 - pow(1 - past / (all - drop), 2)
            let y = past < 0 ? high * (1 - t * t / drop / drop) : past < 0.3 ? 22 * (1 - pow((past - 0.15) / 0.15, 2)) : past < 0.48 ? 6 * (1 - pow((past - 0.39) / 0.09, 2)) : 0
            return CGPoint(x: start.x + (end.x - start.x) * rolled, y: end.y + y * (past < 0 ? 1 : scale))
        }
        roll.values = turns
        roll.calculationMode = .discrete
        for part in [way, roll] {
            part.duration = all
            nut.add(part, forKey: part.keyPath)
        }
        // The sand keeps it for a while.
        Task {
            try? await Task.sleep(for: .seconds(14))
            nut.opacity = 0
            try? await Task.sleep(for: .seconds(1))
            nut.removeFromSuperlayer()
        }
    }
}

/// Numbers that look random but are the same every time.
nonisolated struct Dice: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// From 0 to 1.
    mutating func roll() -> Double { Double.random(in: 0...1, using: &self) }
}
