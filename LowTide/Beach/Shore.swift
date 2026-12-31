import SwiftUI

/// What the beach theme adds to a piece of sea.
nonisolated struct SeaBeach: Equatable {
    enum Ground {
        case water
        /// Sand that rises to the right, up to about half of the picture. On an emptier disk it comes out of the water, with a palm on it.
        case slope
        /// A low bank of sand that shows up when the water drops.
        case bank
    }

    var ground = Ground.water
    /// Where half a coconut floats, from the left.
    var coconut: CGFloat?
    /// The part of the sky where gulls fly, from the left. Words may stand in the rest of it.
    var gulls: ClosedRange<CGFloat>?
    /// Something is done, so the crab waves.
    var isDone = false
}

/// Sand, shells, the crab, a palm, a floating coconut and a gull.
/// All of it lies between the water and a thin veil of the same water, so that everything below the surface looks wet.
final class Shore {
    let layer = CALayer()
    /// Moves up and down with the water.
    let float = CALayer()
    private let sand = Sand(), stage = CALayer(), sky = CALayer()
    private let pictures: BeachPictures
    private var beach = SeaBeach()
    private var size = CGSize.zero
    private var level: CGFloat = 0
    private var crab: Crab?
    private var palm: Palm?
    private var coconut: CALayer?
    private var shells: [CALayer] = []
    private var flights: Task<Void, Never>?
    private var isMoving = false
    private var hasWaved = false

    init(_ pictures: BeachPictures) {
        self.pictures = pictures
        for part in [sky, sand.layer, stage, float] { layer.addSublayer(part) }
    }

    deinit { flights?.cancel() }

    // MARK: The picture

    /// How high the sand is.
    private func crest(_ x: CGFloat) -> CGFloat { Self.crest(x, beach.ground, size) }

    nonisolated static func crest(_ x: CGFloat, _ ground: SeaBeach.Ground, _ size: CGSize) -> CGFloat {
        let part = x / max(1, size.width)
        switch ground {
        case .water: return -10
        case .slope:
            // In a small window it starts further right, next to the buttons and not under them.
            let start = max(0.41, min(0.5, 440 / size.width)), t = min(1, max(0, (part - start) / 0.33))
            return -6 + (size.height * 0.53 + 6) * t * t * (3 - 2 * t) + 2 * t * sin(x / 41)
        case .bank: return size.height * (0.36 + 0.07 * sin(part * 7 + 0.4)) + 1.5 * sin(x / 19)
        }
    }

    /// Where a palm can stand with dry feet, or nil when the water is too high.
    nonisolated static func palmPlace(_ ground: SeaBeach.Ground, _ size: CGSize, level: CGFloat) -> CGPoint? {
        guard ground == .slope else { return nil }
        return stride(from: 0.735, through: 0.8, by: 0.005).map { CGPoint(x: size.width * $0, y: crest(size.width * $0, ground, size) - 9) }.first { $0.y > level + 5 }
    }

    /// Where the coconut can float without touching the sand. That's further out when the water is low.
    nonisolated static func coconutPlace(_ part: CGFloat, _ ground: SeaBeach.Ground, _ size: CGSize, level: CGFloat) -> CGFloat? {
        stride(from: size.width * part, through: 24, by: -8).first { crest($0 + 14, ground, size) < level - 24 }
    }

    /// Takes note of the new level. False when the palm or the coconut would be in the wrong place there.
    func fits(_ level: CGFloat) -> Bool {
        self.level = level
        let isPalmRight = palm.map { $0.layer.position.y > level } ?? (Self.palmPlace(beach.ground, size, level: level) == nil)
        let isCoconutRight = coconut.map { crest($0.position.x + 14) < level - 20 } ?? (beach.coconut.flatMap { Self.coconutPlace($0, beach.ground, size, level: level) } == nil)
        return isPalmRight && isCoconutRight
    }

    /// - Parameters:
    ///   - level: how high the water stands, in points.
    ///   - slid: how far the wave has moved to the left by now.
    func draw(_ beach: SeaBeach, size: CGSize, level: CGFloat, waveHeight: CGFloat, waveLength: CGFloat, slid: CGFloat, scale: CGFloat) {
        self.beach = beach
        self.size = size
        self.level = level
        layer.frame = CGRect(origin: .zero, size: size)
        if beach.ground != .water { drawGround(scale) }
        if let x = beach.coconut.flatMap({ Self.coconutPlace($0, beach.ground, size, level: level) }) { addCoconut(at: x, waveHeight: waveHeight, waveLength: waveLength, slid: slid) }
    }

    private func drawGround(_ scale: CGFloat) {
        let isSlope = beach.ground == .slope, width = size.width
        // Where things lie: from the left, and how far up the sand. Further up is further away, so it's a little smaller.
        // Nothing lies at the right end, where the numbers are.
        let finds: [(String, CGFloat, CGFloat, CGFloat)] = isSlope
            ? [("side-nut", 0.655, 0.78, 0.85), ("side-scallop", 0.765, 0.70, 0.80), ("side-star", 0.592, 0.40, 0.95), ("side-conch", 0.735, 0.20, 0.95)]
            : [("side-star", 0.13, 0.42, 0.95), ("side-scallop", 0.27, 0.66, 0.80), ("side-turret", 0.90, 0.36, 0.95)]
        for (name, part, up, size) in finds {
            let x = width * part, shell = pictures.layer(name, scale: size)
            shell.position = CGPoint(x: x, y: crest(x) * up)
            stage.addSublayer(shell)
            shells.append(shell)
        }

        var shade: (image: CGImage, frame: CGRect)?
        if let foot = Self.palmPlace(beach.ground, size, level: level) {
            let scale = min(0.85, (size.height - foot.y - 8) / 250), palm = Palm(pictures, scale: scale)
            palm.layer.position = foot
            stage.insertSublayer(palm.layer, at: 0)
            self.palm = palm
            shade = pictures.palmShade(foot: foot, scale: scale)
        }

        sand.spread(width: size.width, scale: scale, pictures: pictures, shade: shade, crest: crest)

        let crab = Crab(pictures, scale: isSlope ? 0.92 : 1), up: CGFloat = isSlope ? 0.46 : 0.52
        let range = isSlope ? width * 0.57...width * 0.79 : width * 0.66...width * 0.84
        crab.settle(in: range, at: isSlope ? width * 0.69 : width * 0.76) { [size, beach] x in max(12, Self.crest(x, beach.ground, size) * up) }
        stage.addSublayer(crab.layer)
        self.crab = crab
    }

    /// The coconut goes up and down with the wave below it. The wave needs 14 seconds for one round.
    private func addCoconut(at x: CGFloat, waveHeight: CGFloat, waveLength: CGFloat, slid: CGFloat) {
        let scale = 0.55 + waveHeight * 0.12, nut = pictures.layer("float-half", scale: scale)
        nut.position = CGPoint(x: x, y: 13 * scale)
        let turns = stride(from: 0.0, through: 1, by: 1.0 / 28).map { ((x + slid) / waveLength + $0) * 2 * .pi }
        let bob = CAKeyframeAnimation(keyPath: "transform.translation.y"), tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        bob.values = turns.map { waveHeight * (sin($0) + 0.4 * sin(2 * $0 + 1)) }
        tilt.values = turns.map { 0.13 * cos($0) + 0.09 * sin(3 * $0) }
        for part in [bob, tilt] {
            part.duration = 14
            part.repeatCount = .infinity
            part.calculationMode = .cubic
            part.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
            nut.add(part, forKey: part.keyPath)
        }
        float.addSublayer(nut)
        coconut = nut
    }

    // MARK: Movement

    func move(_ isMoving: Bool) {
        self.isMoving = isMoving
        crab?.live(isMoving)
        palm?.layer.run(isMoving)
        float.run(isMoving)
        if isMoving && beach.isDone && !hasWaved {
            hasWaved = true
            crab?.cheer()
        }
        flights?.cancel()
        flights = nil
        guard isMoving, let part = beach.gulls, size.height - level > 42 else { return }
        flights = Task { [weak self] in
            try? await Task.sleep(for: .seconds(.random(in: 2...5)))
            while !Task.isCancelled {
                self?.sendGull(through: part)
                try? await Task.sleep(for: .seconds(.random(in: 24...45)))
            }
        }
    }

    /// A gull crosses the sky. It beats its wings a few times, and then it glides.
    /// When it can't fly all the way, it comes in from the right and gets smaller in the distance.
    private func sendGull(through part: ClosedRange<CGFloat>) {
        let beat = (0..<10).compactMap { pictures.image("gull-0\($0)") }
        guard sky.sublayers?.isEmpty ?? true, beat.count == 10, let glide = pictures.image("gull-10") else { return }
        let goesFar = part.lowerBound > 0, air = size.height - level, high = level + air * .random(in: 0.5...0.72)
        let sides = [size.width * part.lowerBound - (goesFar ? 0 : 40), size.width * part.upperBound + 40], toRight = !goesFar && Bool.random()
        let from = toRight ? sides[0] : sides[1], to = toRight ? sides[1] : sides[0]
        let gull = CALayer(), bird = CALayer()
        bird.bounds = CGRect(x: 0, y: 0, width: 50, height: 39)
        bird.contents = glide
        if !toRight { bird.transform = CATransform3DMakeScale(-1, 1, 1) }
        gull.addSublayer(bird)
        gull.opacity = 0
        sky.addSublayer(gull)
        let film = CAKeyframeAnimation(keyPath: "contents"), way = CAKeyframeAnimation(keyPath: "position"), distance = CAKeyframeAnimation(keyPath: "transform.scale"), sight = CAKeyframeAnimation(keyPath: "opacity")
        film.values = beat + beat + beat + Array(repeating: glide, count: 26)
        film.calculationMode = .discrete
        film.duration = 4
        film.repeatCount = .infinity
        way.values = stride(from: 0.0, through: 1, by: 0.1).map { CGPoint(x: from + (to - from) * $0, y: high + min(9, air * 0.12) * sin($0 * 9) + (goesFar ? min(40, air * 0.2) * $0 * $0 : 0)) }
        way.calculationMode = .cubic
        distance.values = goesFar ? [1, 0.75, 0.3] : [1, 1]
        sight.values = [1, 1, goesFar ? 0 : 1]
        sight.keyTimes = [0, 0.85, 1]
        for part in [way, distance, sight] { part.duration = Double(abs(to - from)) / (goesFar ? 48 : 62) }
        for (layer, part) in [(bird, film), (gull, way), (gull, distance), (gull, sight)] {
            part.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20)
            layer.add(part, forKey: part.keyPath)
        }
        Task {
            try? await Task.sleep(for: .seconds(way.duration))
            gull.removeFromSuperlayer()
        }
    }

    // MARK: Pointer

    func notice(_ pointer: CGPoint?) { crab?.notice(pointer) }

    private enum Thing { case crab(Crab), palm(Palm), coconut(CALayer), shell(CALayer) }

    private func thing(at point: CGPoint) -> Thing? {
        if let crab, hypot(crab.place.x - point.x, crab.place.y + 10 - point.y) < 28 { return .crab(crab) }
        if let coconut, hypot(coconut.position.x - point.x, float.position.y - point.y) < 20 { return .coconut(coconut) }
        if let shell = shells.first(where: { $0.frame.insetBy(dx: 2, dy: 2).contains(point) }) { return .shell(shell) }
        if let palm, palm.isHit(by: point) { return .palm(palm) }
        return nil
    }

    func isHit(by point: CGPoint) -> Bool { thing(at: point) != nil }

    func click(at point: CGPoint) {
        guard isMoving, let thing = thing(at: point) else { return }
        switch thing {
        case .crab(let crab): crab.poke()
        case .palm(let palm): palm.dropCoconut(on: stage, pictures) { [size, beach] x in max(level, Self.crest(x, beach.ground, size) * 0.86) }
        case .coconut(let coconut): coconut.dip()
        case .shell(let shell): shell.hop()
        }
    }
}

extension CALayer {
    /// A shell jumps when you click it.
    func hop() {
        let hop = CAKeyframeAnimation(keyPath: "transform.translation.y"), turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        hop.values = [0, 10, 13, 10, 0, 3, 0]
        turn.values = [0, 0.25, 0.1, -0.16, 0, 0.04, 0]
        for part in [hop, turn] {
            part.duration = 0.5
            add(part, forKey: part.keyPath)
        }
    }

    /// Something that floats goes under for a moment, and pops up again.
    func dip() {
        let dip = CAKeyframeAnimation(keyPath: "transform.translation.y"), turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        dip.values = [0, -13, 7, -4, 2, 0]
        turn.values = [0, 0.3, -0.24, 0.14, -0.06, 0]
        for part in [dip, turn] {
            part.duration = 1.1
            part.isAdditive = true
            add(part, forKey: "dip " + (part.keyPath ?? ""))
        }
    }
}
