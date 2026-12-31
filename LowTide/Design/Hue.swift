import SwiftUI

/// The sea glass colours. Every section and folder gets one.
/// Text on them was checked for contrast: white everywhere, and dark ink on amber.
nonisolated extension Hue {
    private var hex: (light: UInt32, base: UInt32, deep: UInt32) {
        switch self {
        case .ocean: (0x5CC3F2, 0x1775BE, 0x0A4580)
        case .coral: (0xFFB199, 0xD4452F, 0x8E2418)
        case .lagoon: (0x5FE0B8, 0x0A8463, 0x064E3C)
        case .amber: (0xFFE08A, 0xEFA022, 0xC27A0E)
        case .violet: (0xCBA6FF, 0x8648D2, 0x4A2190)
        case .kelp: (0xA5E07A, 0x35852C, 0x1A561F)
        case .rose: (0xFFA6E0, 0xBD359A, 0x761C62)
        case .stone: (0xB3C0CA, 0x647585, 0x37434E)
        }
    }

    var light: Color { Color(nsColor: NSColor(hex: hex.light)) }
    var base: Color { Color(nsColor: NSColor(hex: hex.base)) }
    var deep: Color { Color(nsColor: NSColor(hex: hex.deep)) }

    /// Text and icons on top of the glass.
    var ink: Color { self == .amber ? Color(nsColor: NSColor(hex: 0x2A1802)) : .white }

    /// Buttons, ticks and links on ordinary backgrounds, in light and dark.
    var action: Color {
        switch self {
        case .ocean: Color(light: 0x1775BE, dark: 0x3D9BD1)
        case .coral: Color(light: 0xD4452F, dark: 0xF0705A)
        case .lagoon: Color(light: 0x0A8463, dark: 0x24A883)
        case .amber: Color(light: 0xA8640C, dark: 0xD08C2C)
        case .violet: Color(light: 0x8648D2, dark: 0xA77BEE)
        case .kelp: Color(light: 0x35852C, dark: 0x54A648)
        case .rose: Color(light: 0xBD359A, dark: 0xDB66BC)
        case .stone: Color(light: 0x647585, dark: 0x8799A8)
        }
    }

    /// Light passing through coloured glass: bright at the top left, deep at the bottom right.
    var glass: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: light.mix(with: base, by: 0.55), location: 0),
                .init(color: base, location: 0.36),
                .init(color: deep, location: 1),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

nonisolated extension Color {
    /// Blends two colours. (SwiftUI's own version needs macOS 15.)
    func mix(with other: Color, by amount: Double) -> Color {
        guard let mixed = NSColor(self).blended(withFraction: amount, of: NSColor(other)) else { return self }
        return Color(nsColor: mixed)
    }
}
