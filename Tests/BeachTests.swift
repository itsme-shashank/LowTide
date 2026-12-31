import AppKit
import SwiftUI
import Testing

/// The beach theme: its pictures, where things may lie, and that it goes away without a trace.
struct BeachTests {
    private let hero = CGSize(width: 964, height: 310), narrow = CGSize(width: 804, height: 310), wide = CGSize(width: 1500, height: 310)

    // MARK: Pictures

    @Test func everyPictureIsThere() throws {
        let pictures = try #require(BeachPictures.now(isNight: false))
        let sheet = CGRect(x: 0, y: 0, width: pictures.sheet.width, height: pictures.sheet.height)
        let used = ["side-star", "side-scallop", "side-conch", "side-turret", "side-nut", "side-half", "float-half", "palm-trunk", "palm-heart", "palm-shade"]
            + Shells.names + (0..<12).map { String(format: "nut-%02d", $0) } + (0..<11).map { String(format: "gull-%02d", $0) }
        for name in used {
            let picture = try #require(pictures.picture(name), "\(name)")
            #expect(sheet.contains(picture.frame), "\(name)")
            #expect(pictures.image(name)?.width == Int(picture.frame.width), "\(name)")
        }
        #expect(Set(pictures.all.map(\.name)).count == pictures.all.count)
        #expect(pictures.all.count { $0.name.contains("frond") } > 10 && pictures.all.count { $0.name.contains("palm-nut") } == 6)
        #expect(pictures.crab.count == 64 && pictures.crab.allSatisfy { $0.width == 156 && $0.height == 84 })
        #expect(pictures.sand != nil && pictures.bed != nil)
    }

    @Test func nightIsDarkerAndKeepsTheShapes() throws {
        func pixels(_ image: CGImage) throws -> [UInt8] {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB)), context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Array(UnsafeRawBufferPointer(start: context.data, count: image.width * image.height * 4))
        }
        let day = try pixels(try #require(BeachPictures.now(isNight: false)?.image("side-scallop"))), night = try pixels(try #require(BeachPictures.now(isNight: true)?.image("side-scallop")))
        #expect(day.count == night.count)
        for i in stride(from: 0, to: day.count, by: 4) {
            #expect(day[i + 3] == night[i + 3])
            #expect(night[i] <= day[i] && night[i + 1] <= day[i + 1] && night[i + 2] <= day[i + 2])
        }
    }

    // MARK: Water

    /// The water comes in two parts with the beach in between. Where there's no beach, it has to look like before.
    @Test(arguments: [ColorScheme.light, .dark]) func openWaterKeepsItsColour(scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let tops = [Tide.waterTop] + Hue.allCases.map(\.base), bottoms = [Tide.waterBottom] + Hue.allCases.map(\.deep)
        for (colors, tint, cover) in [(tops, WaterView.shallowTint, 0.56), (bottoms, WaterView.deepTint, 0.68), (tops, [1, 1, 1], 0.56)] as [([Color], [Float], Float)] {
            for color in colors {
                let whole = color.resolve(in: environment), parts = WaterView.parts(of: whole, front: tint, cover: cover)
                let front = parts.front.components ?? [], behind = parts.behind.components ?? []
                #expect(abs((front.last ?? 0) - CGFloat(cover)) < 0.001 && behind.last == 1)
                for (i, value) in [whole.red, whole.green, whole.blue].enumerated() {
                    #expect(abs(front[i] * CGFloat(cover) + behind[i] * CGFloat(1 - cover) - CGFloat(value)) < 0.004, "\(color) \(i)")
                }
            }
        }
        // Without the beach, the part behind is all of it.
        let plain = Tide.waterTop.resolve(in: environment), alone = WaterView.parts(of: plain, front: [1, 1, 1], cover: 0)
        #expect(alone.front.alpha == 0 && abs((alone.behind.components?[1] ?? 0) - CGFloat(plain.green)) < 0.001)
    }

    // MARK: Where things are

    @Test func thePalmStandsOnDrySand() throws {
        for size in [hero, narrow, wide] {
            for percent in 1...99 {
                let level = size.height * CGFloat(percent) / 100
                guard let foot = Shore.palmPlace(.slope, size, level: level) else {
                    #expect(percent > 44, "no palm at \(percent)% in \(size.width)")
                    continue
                }
                #expect(foot.y > level && foot.y < Shore.crest(foot.x, .slope, size))
                #expect(percent < 52)
            }
        }
        #expect(Shore.palmPlace(.bank, hero, level: 0) == nil && Shore.palmPlace(.water, hero, level: 0) == nil)
    }

    @Test func theCoconutNeverRunsAground() throws {
        for size in [hero, narrow, wide] {
            for percent in 12...98 {
                let level = size.height * CGFloat(percent) / 100, x = try #require(Shore.coconutPlace(0.56, .slope, size, level: level), "\(percent)%")
                #expect(Shore.crest(x + 14, .slope, size) < level - 20)
                #expect(x > 20 && x <= size.width * 0.56)
            }
        }
        // Almost no water: better none than one that lies on the ground.
        #expect(Shore.coconutPlace(0.56, .slope, hero, level: 6) == nil)
        #expect(Shore.coconutPlace(0.8, .water, CGSize(width: 320, height: 118), level: 60) == 320 * 0.8)
    }

    @Test func buttonsAndWordsStayOnTheWater() {
        // The buttons end 440 points from the left, and their middle is 44 points above the bottom.
        for width in stride(from: 780.0, through: 1900, by: 40) {
            let size = CGSize(width: width, height: 310)
            #expect(Shore.crest(440, .slope, size) < 26, "\(width)")
            // The sand always reaches the same height, about half of the picture.
            #expect(abs(Shore.crest(width * 0.9, .slope, size) - 164) < 3)
        }
    }

    @Test func theCrabRunsAwayButNotTooFar() {
        let home: ClosedRange<CGFloat> = 100...300
        for x in stride(from: 100.0, through: 300, by: 10) {
            for pointer in stride(from: x - 40, through: x + 40, by: 8) {
                let goal = Crab.wayOut(from: x, awayFrom: pointer, in: home)
                #expect(home.contains(goal))
                #expect(abs(goal - x) > 20, "from \(x), pointer at \(pointer)")
            }
        }
        // Away from the pointer when there's room, and past it in a corner.
        #expect(Crab.wayOut(from: 200, awayFrom: 190, in: home) == 280)
        #expect(Crab.wayOut(from: 200, awayFrom: 210, in: home) == 120)
        #expect(Crab.wayOut(from: 295, awayFrom: 280, in: home) < 295)
    }

    @Test(arguments: [CGSize(width: 640, height: 520), CGSize(width: 700, height: 728), CGSize(width: 1200, height: 860)])
    func shellsLieBetweenThePieces(size: CGSize) throws {
        let disk = try #require(AppStore.demo().disk), planner = MapPlanner()
        let area = CGRect(x: 14, y: 58, width: size.width - 28, height: size.height - 70), bed = CGRect(x: 0, y: 54, width: size.width, height: size.height - 54)
        for folder in [disk] + disk.children where !folder.children.isEmpty {
            let pebbles = planner.pieces(in: folder, area: area).filter { !$0.isInner }.map(\.pebble), spots = planner.freeSpots(in: folder, area: area, bed: bed)
            #expect(spots.count >= 3 && spots.count <= 7, "\(folder.name)")
            for spot in spots {
                #expect(bed.insetBy(dx: 8, dy: 8).contains(CGPoint(x: spot.x, y: spot.y)))
                for pebble in pebbles { #expect(pebble.points().allSatisfy { hypot($0.x - spot.x, $0.y - spot.y) >= spot.room - 0.01 }) }
            }
            for (i, a) in spots.enumerated() { for b in spots.dropFirst(i + 1) { #expect(hypot(a.x - b.x, a.y - b.y) > 96) } }
            #expect(planner.freeSpots(in: folder, area: area, bed: bed) == spots)
        }
    }

    // MARK: On and off

    private func sea(_ beach: SeaBeach?, level: Double = 0.41, scheme: ColorScheme = .light) -> WaterSurface {
        WaterSurface(level: level, waitingLevel: level, waveHeight: 3.5, waveLength: 340, isMoving: true, colorScheme: scheme, beach: beach)
    }

    @Test func onlyThingsOnTheBeachCanBeClicked() throws {
        let view = WaterView(frame: CGRect(origin: .zero, size: hero)), beach = SeaBeach(ground: .slope, coconut: 0.56)
        view.configure(sea(beach))
        view.layoutSubtreeIfNeeded()
        let crab = CGPoint(x: hero.width * 0.69, y: Shore.crest(hero.width * 0.69, .slope, hero) * 0.46 + 10), palm = try #require(Shore.palmPlace(.slope, hero, level: 127))
        let things = [crab, CGPoint(x: palm.x + 4, y: palm.y + 40), CGPoint(x: hero.width * 0.56, y: 127)]
        #expect(view.trackingAreas.count == 1)
        for point in things { #expect(view.hitTest(point) === view, "\(point)") }
        for point in [CGPoint(x: 60, y: 60), CGPoint(x: 300, y: 200), CGPoint(x: 930, y: 60)] { #expect(view.hitTest(point) == nil, "\(point)") }

        // Without the theme, nothing of it is left.
        view.configure(sea(nil))
        view.layoutSubtreeIfNeeded()
        for point in things { #expect(view.hitTest(point) == nil) }
        #expect(view.trackingAreas.isEmpty)
        #expect(view.menu(for: NSEvent()) == nil)
    }

    @Test func thePalmComesOutOfTheWater() throws {
        let view = WaterView(frame: CGRect(origin: .zero, size: hero)), beach = SeaBeach(ground: .slope, coconut: 0.56)
        view.configure(sea(beach, level: 0.7))
        view.layoutSubtreeIfNeeded()
        let trunk = try #require(Shore.palmPlace(.slope, hero, level: hero.height * 0.3)), point = CGPoint(x: trunk.x + 4, y: trunk.y + 60)
        #expect(view.hitTest(point) == nil)
        view.configure(sea(beach, level: 0.3))
        #expect(view.hitTest(point) === view)
        view.configure(sea(beach, level: 0.7))
        #expect(view.hitTest(point) == nil)
    }

    /// The front of the water has two parts. A gap between them would be a bright line, and an overlap a dark one.
    @Test(arguments: [0.41, 0.553, 0.7]) func theFrontOfTheWaterHasNoSeam(level: Double) throws {
        let view = WaterView(frame: CGRect(origin: .zero, size: hero))
        view.configure(sea(nil, level: level))
        view.layoutSubtreeIfNeeded()
        // Turned on while the app is running.
        view.configure(sea(SeaBeach(ground: .slope), level: level))
        let layers = try #require(view.layer?.sublayers), body = try #require(layers.last { $0 is CAGradientLayer })
        let shapes = layers.compactMap { $0 as? CAShapeLayer }, crest = try #require(shapes.dropLast().last), path = try #require(crest.path)
        #expect(!body.isHidden && !crest.isHidden)
        let end = crest.position.y + path.boundingBoxOfPath.minY
        #expect(end == body.position.y && end == end.rounded())
    }

    @Test func theMenuTurnsItOff() throws {
        let before = UserDefaults.standard.object(forKey: BeachTheme.key)
        defer { UserDefaults.standard.set(before, forKey: BeachTheme.key) }
        UserDefaults.standard.set(true, forKey: BeachTheme.key)
        let item = try #require(BeachTheme.menu.items.first), target = try #require(item.target)
        #expect(item.title == "Turn Off Beach Theme")
        _ = target.perform(item.action)
        #expect(UserDefaults.standard.object(forKey: BeachTheme.key) as? Bool == false)
    }
}
