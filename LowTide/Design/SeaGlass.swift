import SwiftUI

/// Distances from a centre to the edge in every direction. Animatable, so one outline can melt into another.
nonisolated struct Radii: VectorArithmetic, Sendable {
    var values: [Double]

    static var zero: Radii { Radii(values: []) }
    static func + (a: Radii, b: Radii) -> Radii { combine(a, b, +) }
    static func - (a: Radii, b: Radii) -> Radii { combine(a, b, -) }
    mutating func scale(by factor: Double) { for i in values.indices { values[i] *= factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    private static func combine(_ a: Radii, _ b: Radii, _ op: (Double, Double) -> Double) -> Radii {
        if a.values.isEmpty { return Radii(values: b.values.map { op(0, $0) }) }
        if b.values.isEmpty { return Radii(values: a.values.map { op($0, 0) }) }
        return Radii(values: zip(a.values, b.values).map(op))
    }
}

/// The smooth outline of a piece of sea glass, drawn around the middle of its frame.
nonisolated struct PebbleShape: Shape {
    var radii: Radii

    var animatableData: Radii {
        get { radii }
        set { radii = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let count = radii.values.count
        guard count > 2 else { return Path() }
        let points = radii.values.enumerated().map { step, radius in
            let angle = Double(step) / Double(count) * 2 * .pi
            return CGPoint(x: rect.midX + cos(angle) * radius, y: rect.midY + sin(angle) * radius)
        }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: middle(points[count - 1], points[0]))
        for i in 0..<count { path.addQuadCurve(to: middle(points[i], points[(i + 1) % count]), control: points[i]) }
        path.closeSubpath()
        return path
    }
}

/// Coloured glass in any shape: light comes in at the top left and glows out at the bottom right.
struct SeaGlass<Outline: Shape>: View {
    let outline: Outline
    let hue: Hue
    /// 1 for a full piece, lower for something flatter.
    var shine = 1.0

    var body: some View {
        GeometryReader { geo in
            let size = max(geo.size.width, geo.size.height)
            ZStack {
                outline.fill(hue.glass)
                outline.fill(RadialGradient(colors: [hue.light.opacity(0.75 * shine), hue.light.opacity(0)], center: UnitPoint(x: 0.82, y: 0.9), startRadius: 0, endRadius: size * 0.5))
                outline.fill(RadialGradient(colors: [.white.opacity(0.5 * shine), .white.opacity(0)], center: UnitPoint(x: 0.24, y: 0.12), startRadius: 0, endRadius: size * 0.42))
                outline.stroke(
                    LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.1), .white.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: min(1.5, max(0.75, size * 0.012))
                )
            }
        }
    }
}

/// A small piece of glass with a symbol on it. Used wherever an icon needs a colour.
struct GlassTile: View {
    let symbol: String
    let hue: Hue
    var size: CGFloat = 34

    var body: some View {
        SeaGlass(outline: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous), hue: hue, shine: 0.8)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(hue.ink)
                    .shadow(color: .black.opacity(hue == .amber ? 0 : 0.25), radius: 1, y: 0.5)
            }
            .shadow(color: hue.deep.opacity(size > 26 ? 0.35 : 0), radius: size * 0.12, y: size * 0.07)
            .accessibilityHidden(true)
    }
}

// MARK: - Movement

extension View {
    /// Lifts something into place when its screen opens. Later items follow the first ones.
    func risesIn(_ order: Int = 0) -> some View { modifier(RisesIn(order: order)) }
}

private struct RisesIn: ViewModifier {
    let order: Int
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isStill) private var isStill

    func body(content: Content) -> some View {
        content
            .opacity(isShown || isStill ? 1 : 0)
            .offset(y: isShown || isStill || reduceMotion ? 0 : 18)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.82).delay(Double(order) * 0.055)) { isShown = true }
            }
    }
}

/// A number that counts up when it appears, and rolls to a new value when it changes.
struct RollingNumber: View {
    let value: Double
    var format: (Double) -> String = sizeText
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isStill) private var isStill

    var body: some View {
        Counter(value: isStill ? value : shown, format: format)
            .onAppear { roll(to: value, seconds: 0.9) }
            .onChange(of: value) { roll(to: value, seconds: 1.1) }
            .accessibilityLabel(format(value))
    }

    private func roll(to target: Double, seconds: Double) {
        withAnimation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: seconds)) { shown = target }
    }

    private struct Counter: View, @MainActor Animatable {
        var value: Double
        let format: (Double) -> String
        var animatableData: Double {
            get { value }
            set { value = newValue }
        }
        var body: some View { Text(format(value)).monospacedDigit() }
    }
}
