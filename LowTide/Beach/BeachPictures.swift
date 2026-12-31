import Accelerate
import SwiftUI

/// The pictures of the beach: the palm in pieces, the crab, shells, coconuts and a gull.
/// They're drawn from the same shapes as the beach on LowTide's website.
final class BeachPictures {
    /// One picture out of the big one. Sizes are in pixels, two for every point on the screen.
    nonisolated struct Picture: Decodable {
        let name: String
        let rect: [CGFloat]
        /// The spot that stays in place when the picture turns, from its top left corner.
        let pin: [CGFloat]
        /// Only for parts of the palm: where that spot is, from the foot of the trunk.
        let at: [CGFloat]?

        var frame: CGRect { CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3]) }
    }

    let isNight: Bool
    /// Parts of the palm come first, from the back to the front.
    let all: [Picture]
    let sheet: CGImage
    /// Every movement of the crab, frame by frame.
    let crab: [CGImage]
    /// Ripples and grains in grey. Lighter ones brighten the sand, and darker ones shade it.
    /// `sand` is a beach seen from the side, and `bed` is the sea bed seen from above.
    private(set) lazy var sand = Self.file("Sand")
    private(set) lazy var bed = Self.file("Bed")

    // Unpacked pictures take up a lot of memory, so they're only kept while something on the screen uses them.
    private static weak var day: BeachPictures?
    private static weak var night: BeachPictures?

    /// Nil when the files can't be read. LowTide then looks the way it does without the beach.
    static func now(isNight: Bool) -> BeachPictures? {
        if let known = isNight ? night : day { return known }
        let new = BeachPictures(isNight: isNight)
        if isNight { night = new } else { day = new }
        return new
    }

    private init?(isNight: Bool) {
        // Moonlight takes away most of the light, and leaves a little more of the blue.
        let light: Light? = isNight ? (124, 143, 186) : nil
        guard let sheet = Self.file("Beach", light: light), let crab = Self.file("Crab", light: light).map(Crab.frames(in:)),
              let list = Self.bundle.url(forResource: "Beach", withExtension: "json").flatMap({ try? Data(contentsOf: $0) }),
              let all = try? JSONDecoder().decode([Picture].self, from: list) else { return nil }
        self.isNight = isNight
        self.all = all
        self.sheet = sheet
        self.crab = crab
    }

    /// How much of the red, green and blue stays, out of 256.
    private typealias Light = (red: Int16, green: Int16, blue: Int16)

    /// Reads a picture and unpacks it. After that, it costs nothing to cut a piece out of it.
    private static func file(_ name: String, light: Light? = nil) -> CGImage? {
        // Otherwise, the system would keep a second copy of the unpacked picture.
        let once = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let url = bundle.url(forResource: name, withExtension: "png"), let source = CGImageSourceCreateWithURL(url as CFURL, once),
              let image = CGImageSourceCreateImageAtIndex(source, 0, once), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let light {
            var pixels = vImage_Buffer(data: context.data, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width), rowBytes: context.bytesPerRow)
            let stays = [light.red, 0, 0, 0, 0, light.green, 0, 0, 0, 0, light.blue, 0, 0, 0, 0, 256]
            vImageMatrixMultiply_ARGB8888(&pixels, &pixels, stays, 256, nil, nil, vImage_Flags(kvImageNoFlags))
        }
        return context.makeImage()
    }

    /// The tests carry these files in their own bundle.
    private static var bundle: Bundle { Bundle(for: AppStore.self) }

    func picture(_ name: String) -> Picture? { all.first { $0.name == name } }

    func image(_ picture: Picture) -> CGImage? { sheet.cropping(to: picture.frame) }

    func image(_ name: String) -> CGImage? { picture(name).flatMap(image) }

    /// How large a picture is, with its pin at 0, 0.
    func frame(_ picture: Picture, scale: CGFloat) -> CGRect {
        CGRect(x: -picture.pin[0] / 2 * scale, y: (picture.pin[1] - picture.rect[3]) / 2 * scale, width: picture.rect[2] / 2 * scale, height: picture.rect[3] / 2 * scale)
    }

    /// The shadow of a palm on the sand, for `Sand`.
    func palmShade(foot: CGPoint, scale: CGFloat) -> (image: CGImage, frame: CGRect)? {
        guard let shade = picture("palm-shade"), let image = image(shade) else { return nil }
        return (image, frame(shade, scale: scale).offsetBy(dx: foot.x, dy: foot.y))
    }

    /// A layer with one picture. Its position is where the pin is.
    func layer(_ name: String, scale: CGFloat = 1) -> CALayer {
        let layer = CALayer()
        guard let picture = picture(name) else { return layer }
        layer.contents = image(picture)
        layer.bounds = CGRect(origin: .zero, size: frame(picture, scale: scale).size)
        layer.anchorPoint = CGPoint(x: picture.pin[0] / picture.rect[2], y: 1 - picture.pin[1] / picture.rect[3])
        layer.minificationFilter = .trilinear
        return layer
    }
}

extension EnvironmentValues {
    /// The beach theme. People can turn it off in Settings, in the View menu or on the beach itself.
    @Entry var hasBeach = false
}

/// The setting behind the beach theme. It's on until someone turns it off.
final class BeachTheme: NSObject {
    static let key = "showsBeach"
    private static let shared = BeachTheme()

    /// For a right-click on something on the beach.
    static var menu: NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Turn Off Beach Theme", action: #selector(turnOff), keyEquivalent: "").target = shared
        return menu
    }

    @objc private func turnOff() { UserDefaults.standard.set(false, forKey: Self.key) }
}

/// Something the sea left behind, next to a few words.
struct Find: View {
    let name: String
    var size: CGFloat = 56
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let image = BeachPictures.now(isNight: colorScheme == .dark)?.image(name) {
            Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
        }
    }
}

extension CALayer {
    /// Stops everything in this layer where it is, or lets it carry on from there.
    func run(_ isRunning: Bool) {
        guard isRunning == (speed == 0) else { return }
        if isRunning {
            let pausedAt = timeOffset
            speed = 1
            timeOffset = 0
            beginTime = 0
            beginTime = convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        } else {
            timeOffset = convertTime(CACurrentMediaTime(), from: nil)
            speed = 0
        }
    }
}
