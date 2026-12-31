import AppKit

/// Sand with ripples, grains and a soft edge. It's painted once for each size, and then it only lies there.
final class Sand: NSObject, CALayerDelegate {
    /// Only as large as the sand, because empty pixels would take up memory too.
    let layer = CALayer()
    private var paint: (CGContext) -> Void = { _ in }

    override init() {
        super.init()
        layer.delegate = self
    }

    /// - Parameters:
    ///   - width: how wide the whole scene is. The sand reaches its right end.
    ///   - shade: a shadow that falls on it, and where.
    ///   - crest: how high the sand is at every place, from the bottom.
    func spread(width: CGFloat, scale: CGFloat, pictures: BeachPictures, shade: (image: CGImage, frame: CGRect)?, crest: (CGFloat) -> CGFloat) {
        let step: CGFloat = 4, all = stride(from: 0, through: width + step, by: step).map { CGPoint(x: $0, y: crest($0)) }
        let edge = Array(all.drop { $0.y < -2 }), high = edge.map(\.y).max() ?? 0, start = min(width, edge.first?.x ?? width)
        layer.contentsScale = scale
        layer.frame = CGRect(x: start, y: 0, width: width - start, height: max(0, high + 2).rounded(.up))
        layer.setNeedsDisplay()
        paint = { context in
            context.translateBy(x: -start, y: 0)
            let shape = CGMutablePath()
            shape.addLines(between: [CGPoint(x: start, y: -2)] + edge + [CGPoint(x: width + step, y: -2)])
            shape.closeSubpath()
            context.addPath(shape)
            context.clip()

            // Brighter towards the edge, where the light comes from.
            let colors: [UInt32] = pictures.isNight ? [0x868D9B, 0x69707E, 0x4C5260] : [0xFFF4E1, 0xF7E4C3, 0xEBD2A6]
            if let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map { NSColor(hex: $0).cgColor } as CFArray, locations: [0, 0.4, 1]) {
                context.drawLinearGradient(light, start: CGPoint(x: width * 0.3, y: high), end: CGPoint(x: width * 0.5, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }

            // The ripples follow the edge up and down, so every strip gets its own height.
            if let grains = pictures.sand {
                let tile = CGFloat(grains.width) / 2
                context.setBlendMode(.hardLight)
                context.interpolationQuality = .low
                for point in edge where point.y > 0 {
                    context.saveGState()
                    context.clip(to: CGRect(x: point.x, y: 0, width: step, height: point.y + 1))
                    context.draw(grains, in: CGRect(x: (point.x / tile).rounded(.down) * tile, y: 0, width: tile, height: max(60, point.y)))
                    context.restoreGState()
                }
                context.setBlendMode(.normal)
            }
            if let shade {
                context.setAlpha(0.75)
                context.draw(shade.image, in: shade.frame)
                context.setAlpha(1)
            }
            context.setStrokeColor(NSColor(white: 1, alpha: pictures.isNight ? 0.2 : 0.7).cgColor)
            context.setLineWidth(1.6)
            context.addLines(between: edge)
            context.strokePath()
        }
    }

    func draw(_ layer: CALayer, in context: CGContext) { paint(context) }

    /// New sand is there at once, without a fade.
    func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { NSNull() }
}
