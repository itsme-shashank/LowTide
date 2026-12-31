import SwiftUI

/// Water filled up to `level` (0 is empty, 1 is full), with a still wave on top.
nonisolated struct WaveShape: Shape {
    var level: Double
    var phase: Double
    var height: Double
    var length: Double = 340

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let surface = rect.maxY - rect.height * level
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, through: rect.maxX + 5, by: 5) {
            let t = Double(x - rect.minX) / length * 2 * .pi
            path.addLine(to: CGPoint(x: x, y: surface + height * (sin(t + phase) + 0.45 * sin(t * 1.7 - phase * 0.6))))
        }
        path.addLine(to: CGPoint(x: rect.maxX + 5, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension EnvironmentValues {
    /// Shows everything finished and without movement: for small gauges, previews and screenshots.
    @Entry var isStill = false
    /// False once the pointer has rested for a while. Water and light then rest too, to save energy.
    @Entry var isAwake = true
}

/// The LowTide picture of a disk: water is used space, air is free space.
/// `waitingLevel` shows files that are in the Trash and about to be freed as paler water.
struct TideWater: View {
    var level: Double
    var waitingLevel: Double
    var waveHeight = 3.5
    var waveLength = 340.0
    /// Colours the scene for one section. Without it, this is the disk's own blue water under a pale sky.
    var hue: Hue?
    /// Bubbles that rise each second while something is happening. A few also rise when the scene opens.
    var bubbles = 0.0
    /// What the beach theme adds. Without the theme there's only water.
    var beach: SeaBeach?
    @State private var isFresh = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isStill) private var isStill
    @Environment(\.isAwake) private var isAwake
    @Environment(\.hasBeach) private var hasBeach

    var body: some View {
        let beach = hasBeach ? beach : nil, isCalm = isStill || reduceMotion
        ZStack {
            sky
            if beach == nil && isCalm {
                WaveShape(level: max(waitingLevel, level) + 0.02, phase: 2.6, height: waveHeight * 1.3, length: waveLength * 1.3)
                    .fill(hue.map { $0.light.opacity(0.35) } ?? Tide.waterBack.opacity(0.55))
                WaveShape(level: level, phase: 0.8, height: waveHeight, length: waveLength)
                    .fill(LinearGradient(colors: [hue?.base ?? Tide.waterTop, hue?.deep ?? Tide.waterBottom], startPoint: .top, endPoint: .bottom))
            } else {
                WaterSurface(
                    level: level, waitingLevel: waitingLevel, waveHeight: waveHeight, waveLength: waveLength,
                    isMoving: isAwake && !isCalm && activeState != .inactive, colorScheme: colorScheme, hue: hue,
                    bubbles: isCalm ? 0 : max(bubbles, isFresh ? 7 : 0), beach: beach
                )
            }
        }
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(3))
            isFresh = false
        }
    }

    private var sky: LinearGradient {
        if let hue {
            LinearGradient(colors: [hue.light.mix(with: hue.base, by: 0.5), hue.base], startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            LinearGradient(colors: [Tide.airTop, Tide.airBottom], startPoint: .top, endPoint: .bottom)
        }
    }
}
