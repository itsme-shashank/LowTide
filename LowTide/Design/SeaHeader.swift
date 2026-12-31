import SwiftUI

/// The top of a section: moving water in the section's own colour, with what matters most on it.
struct SeaHeader<Trailing: View>: View {
    let hue: Hue
    let symbol: String
    let title: String
    let detail: String
    /// How high the water stands, from 0 to 1.
    var level = 0.6
    @ViewBuilder var trailing: Trailing
    /// The middle of the free water between the words and what's on the right, if there's room for a coconut.
    @State private var gap: CGFloat?

    var body: some View {
        ZStack {
            TideWater(level: level, waitingLevel: level, waveHeight: 3, waveLength: 280, hue: hue, beach: SeaBeach(coconut: gap))
            HStack(spacing: 18) {
                GlassTile(symbol: symbol, hue: hue, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 27, weight: .bold, design: .rounded)).tracking(-0.4)
                        .contentTransition(.numericText())
                    Text(detail).font(.callout)
                }
                Color.clear.frame(minWidth: 12).frame(height: 1).layoutPriority(-1)
                    .onGeometryChange(for: CGFloat?.self) { geo in
                        guard geo.size.width > 110, let header = geo.bounds(of: .named("header")) else { return nil }
                        // In steps, so it doesn't jump with every letter.
                        return ((geo.size.width / 2 - header.minX) / header.width * 20).rounded() / 20
                    } action: { gap = $0 }
                trailing
            }
            .foregroundStyle(hue.ink)
            .padding(.horizontal, 22)
        }
        .coordinateSpace(.named("header"))
        .frame(height: 108)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .shadow(color: hue.deep.opacity(0.28), radius: 12, y: 6)
        .animation(.snappy, value: title)
    }
}

extension SeaHeader where Trailing == EmptyView {
    init(hue: Hue, symbol: String, title: String, detail: String, level: Double = 0.6) {
        self.init(hue: hue, symbol: symbol, title: title, detail: detail, level: level) { EmptyView() }
    }
}

/// The page behind a section, with a soft glow in its colour.
struct SeaPage: View {
    let hue: Hue
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            Tide.page
            RadialGradient(colors: [hue.light.opacity(isDark ? 0.1 : 0.3), hue.light.opacity(0)], center: .topTrailing, startRadius: 0, endRadius: 760)
            RadialGradient(colors: [hue.base.opacity(isDark ? 0.2 : 0.1), hue.base.opacity(0)], center: .bottomLeading, startRadius: 0, endRadius: 680)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Draws a chart in from the left when it appears.
    func drawsIn() -> some View { modifier(DrawsIn()) }
}

private struct DrawsIn: ViewModifier {
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isStill) private var isStill

    func body(content: Content) -> some View {
        content
            .mask(alignment: .leading) {
                Rectangle().padding(-30).scaleEffect(x: isDrawn || isStill || reduceMotion ? 1 : 0, anchor: .leading)
            }
            .onAppear { withAnimation(.easeInOut(duration: 1).delay(0.15)) { isDrawn = true } }
    }
}
