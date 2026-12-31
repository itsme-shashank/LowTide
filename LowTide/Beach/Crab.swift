import AppKit

/// LowTide's crab. It walks sideways, waves, eats, and runs away from the pointer.
final class Crab {
    /// Where the movements are in the picture, which has eight frames in a row.
    private enum Frames {
        static let size = CGSize(width: 78, height: 42), inRow = 8, count = 64
        static let walk = Array(0..<12), snack = Array(49..<61), lower = [61, 62, 63]
        static let raise = [18, 19, 20], wave = Array(21..<31), jump = Array(31..<39), snap = Array(39..<47)
        static let ahead = 12, left = 13, right = 14, ducking = 16, hidden = 17
        /// Its feet are here, from the top left corner.
        static let feet = CGPoint(x: 37.5, y: 32)
        /// How far it gets with one round of `walk`.
        static let stride: CGFloat = 12.8
    }

    /// Its feet are at this layer's position.
    let layer = CALayer()
    /// How far it may go to both sides, and the height of the sand there.
    private(set) var range: ClosedRange<CGFloat> = 0...0
    private var ground: (CGFloat) -> CGFloat = { _ in 0 }
    private let scale: CGFloat
    private let frames: [CGImage]
    private var life: Task<Void, Never>?
    private var isLively = false
    private var isActing = false
    private var braveUntil = ContinuousClock.now

    init(_ pictures: BeachPictures, scale: CGFloat) {
        self.scale = scale
        frames = pictures.crab
        layer.bounds = CGRect(x: 0, y: 0, width: Frames.size.width * scale, height: Frames.size.height * scale)
        layer.anchorPoint = CGPoint(x: Frames.feet.x / Frames.size.width, y: 1 - Frames.feet.y / Frames.size.height)
        layer.minificationFilter = .trilinear
        show(Frames.ahead)
    }

    deinit { life?.cancel() }

    /// Where it is right now, also on the way to somewhere.
    var place: CGPoint { layer.presentation()?.position ?? layer.position }

    // MARK: Where it lives

    /// Gives it a stretch of sand. It moves there at once when the stretch is somewhere else.
    func settle(in range: ClosedRange<CGFloat>, at x: CGFloat? = nil, ground: @escaping (CGFloat) -> CGFloat) {
        self.range = range
        self.ground = ground
        let x = min(max(x ?? layer.position.x, range.lowerBound), range.upperBound)
        layer.removeAnimation(forKey: "way")
        layer.position = CGPoint(x: x, y: ground(x))
        layer.transform = CATransform3DMakeRotation(slope(at: x), 0, 0, 1)
    }

    /// Lets it go about its day, or stand still once it's done with what it's doing.
    func live(_ isLively: Bool) {
        guard isLively != self.isLively else { return }
        self.isLively = isLively
        if isLively && !isActing { act { _ in } }
    }

    // MARK: What happens to it

    /// Somebody clicked it.
    func poke() {
        braveUntil = .now + .seconds(4)
        act { crab in
            await crab.play(Frames.jump, seconds: 0.33)
            for _ in 0..<3 { await crab.play(Frames.snap, seconds: 0.35) }
            await crab.play(Frames.lower, seconds: 0.15)
        }
    }

    /// Looks at the pointer, and runs away when it comes too close.
    func notice(_ pointer: CGPoint?) {
        guard let pointer else {
            if !isActing { show(Frames.ahead) }
            return
        }
        let away = place.x - pointer.x
        if isLively, .now > braveUntil, abs(away) < 46 * scale, abs(place.y + 14 * scale - pointer.y) < 36 * scale {
            braveUntil = .now + .seconds(5)
            let goal = Self.wayOut(from: place.x, awayFrom: pointer.x, in: range)
            act { crab in
                await crab.walk(to: goal, speed: 4)
                await crab.play([Frames.ducking, Frames.hidden, Frames.hidden, Frames.hidden, Frames.hidden, Frames.ducking], seconds: 1.2)
            }
        } else if !isActing {
            show(abs(away) < 26 * scale ? Frames.ahead : away > 0 ? Frames.left : Frames.right)
        }
    }

    /// Something good happened, like a cleanup.
    func cheer() {
        act { crab in
            await crab.play(Frames.raise, seconds: 0.2)
            for _ in 0..<3 { await crab.play(Frames.wave, seconds: 0.75) }
            await crab.play(Frames.raise.reversed(), seconds: 0.2)
        }
    }

    /// Walks out of the picture, or back in.
    func go(to x: CGFloat) { act { await $0.walk(to: x, speed: 2.4) } }

    /// To the side with more room, but not out of its stretch of sand.
    nonisolated static func wayOut(from x: CGFloat, awayFrom pointer: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let toRight = range.upperBound - x, toLeft = x - range.lowerBound, far: CGFloat = 80
        let goesRight = x >= pointer ? toRight > far / 2 || toRight > toLeft : toLeft < far / 2 && toRight > toLeft
        return goesRight ? min(x + far, range.upperBound) : max(x - far, range.lowerBound)
    }

    // MARK: What it does

    /// Starts something else right away. After that, it goes on with its day.
    private func act(_ act: @escaping (Crab) async -> Void) {
        life?.cancel()
        stop()
        isActing = true
        life = Task { [weak self] in
            if let self { await act(self) }
            while !Task.isCancelled {
                self?.isActing = false
                guard self?.isLively == true else { return }
                try? await Task.sleep(for: .seconds(.random(in: 2.5...7)))
                guard !Task.isCancelled, let self, isLively else { return }
                isActing = true
                await whateverItLikes()
            }
        }
    }

    /// Leaves it where it is, in the middle of a step if need be.
    private func stop() {
        if layer.animation(forKey: "way") != nil, let now = layer.presentation() {
            withoutAnimation {
                layer.position = now.position
                layer.transform = now.transform
            }
        }
        layer.removeAnimation(forKey: "way")
        layer.removeAnimation(forKey: "film")
        show(Frames.ahead)
    }

    private func whateverItLikes() async {
        switch Int.random(in: 0..<10) {
        case 0..<6: await walk(to: .random(in: range))
        case 6..<8:
            await play(Frames.raise, seconds: 0.25)
            for _ in 0..<2 { await play(Frames.wave, seconds: 0.85) }
            await play(Frames.raise.reversed(), seconds: 0.25)
        default: for _ in 0..<3 { await play(Frames.snack, seconds: 1.3) }
        }
    }

    /// Crabs walk sideways. To the left, the same steps run backwards.
    private func walk(to goal: CGFloat, speed: Double = 1) async {
        let start = place.x, far = abs(goal - start)
        guard far > 3 else { return }
        let round = 0.6 / speed, seconds = far / (Frames.stride * scale) * round
        let stops = stride(from: 0, through: 1, by: 1 / max(1, (far / 16).rounded())).map { start + (goal - start) * $0 }
        let way = CAAnimationGroup(), move = CAKeyframeAnimation(keyPath: "position"), lean = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        move.values = stops.map { CGPoint(x: $0, y: ground($0)) }
        lean.values = stops.map(slope)
        for part in [move, lean] { part.duration = seconds }
        way.animations = [move, lean]
        way.duration = seconds
        way.preferredFrameRateRange = Self.rate(Double(Frames.walk.count) / round)
        withoutAnimation {
            layer.position = CGPoint(x: goal, y: ground(goal))
            layer.transform = CATransform3DMakeRotation(slope(at: goal), 0, 0, 1)
        }
        layer.add(way, forKey: "way")
        await play(goal > start ? Frames.walk : Frames.walk.reversed(), seconds: round, rounds: seconds / round)
    }

    private func slope(at x: CGFloat) -> CGFloat { atan((ground(x + 8) - ground(x - 8)) / 16) * 0.8 }

    /// Shows some frames one after the other, and then lets it stand again.
    private func play(_ frames: [Int], seconds: Double, rounds: Double = 1) async {
        guard !Task.isCancelled else { return }
        let film = CAKeyframeAnimation(keyPath: "contents")
        film.values = frames.map { self.frames[$0] }
        film.calculationMode = .discrete
        film.duration = seconds
        film.repeatCount = Float(rounds)
        film.preferredFrameRateRange = Self.rate(Double(frames.count) / seconds)
        show(Frames.ahead)
        layer.add(film, forKey: "film")
        try? await Task.sleep(for: .seconds(seconds * rounds))
    }

    /// The fastest movement sets the pace for the whole window. So the crab is only as fast as the water, unless it has to be quick.
    private static func rate(_ framesPerSecond: Double) -> CAFrameRateRange {
        framesPerSecond < 21 ? CAFrameRateRange(minimum: 10, maximum: 20, preferred: 20) : CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
    }

    private func show(_ frame: Int) { withoutAnimation { layer.contents = frames[frame] } }

    /// Cuts the picture into its frames, from the top left. If a layer showed parts of the whole picture instead,
    /// Core Animation would never give back all of the memory it uses for that.
    static func frames(in picture: CGImage) -> [CGImage] {
        let wide = Frames.size.width * 2, high = Frames.size.height * 2
        return (0..<Frames.count).compactMap { picture.cropping(to: CGRect(x: CGFloat($0 % Frames.inRow) * wide, y: CGFloat($0 / Frames.inRow) * high, width: wide, height: high)) }
    }
}

func withoutAnimation(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}
