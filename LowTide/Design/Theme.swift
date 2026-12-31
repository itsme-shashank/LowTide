import SwiftUI

nonisolated extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

nonisolated extension Color {
    /// A colour with separate, hand-picked light and dark values.
    init(light: UInt32, dark: UInt32) {
        let pick: @Sendable (NSAppearance) -> NSColor = { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        }
        self.init(nsColor: NSColor(name: nil, dynamicProvider: pick))
    }
}

/// Backgrounds, water and state colours. The colours of sections and folders are in Hue.
nonisolated enum Tide {
    static let accent = Color(light: 0x0B6699, dark: 0x3D9BD1)
    static let link = Color(light: 0x0B6699, dark: 0x6BC1F0)

    static let page = Color(light: 0xF3F5F7, dark: 0x13181D)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1D242B)
    static let hairline = Color(light: 0xE1E6EB, dark: 0x303942)

    // Water and shore
    static let waterTop = Color(light: 0x1F7FB1, dark: 0x1B6A97)
    static let waterBottom = Color(light: 0x0A3553, dark: 0x06223A)
    static let waterBack = Color(light: 0x86C5E2, dark: 0x347FA6)
    static let airTop = Color(light: 0xDFEBF1, dark: 0x1B2630)
    static let airBottom = Color(light: 0xF8F0E1, dark: 0x2A3843)

    // How recently something was opened
    static let recent = Color(light: 0x17659C, dark: 0x48A6E0)
    static let thisYear = Color(light: 0x56AEE6, dark: 0x266FA6)
    static let forgotten = Color(light: 0xE39B2D, dark: 0xCF8A2A)

    // State. Always shown with an icon and words, never colour alone.
    static let good = Color(light: 0x0A8A1D, dark: 0x3CC653)
    static let warning = Color(light: 0xB87700, dark: 0xFBB315)
    static let critical = Color(light: 0xC9302F, dark: 0xF07070)
}

nonisolated enum Motion {
    /// Default for interface changes: settles without bouncing.
    static let settle = Animation.spring(response: 0.38, dampingFraction: 1)
    /// Water moving to a new level.
    static let tide = Animation.spring(response: 1.5, dampingFraction: 0.82)
}

/// Formats a size in GB the way Finder does: "9.8 GB", "640 MB".
nonisolated func sizeText(_ gb: Double) -> String { Int64((gb * 1e9).rounded()).sizeText }

nonisolated extension Date {
    static func daysAgo(_ days: Double) -> Date { .now.addingTimeInterval(-days * 86_400) }
    static func inDays(_ days: Double) -> Date { .now.addingTimeInterval(days * 86_400) }
    var dayAndMonth: String { formatted(.dateTime.day().month(.wide)) }
    /// "9 March", or "March 2028" for a day so far away that it needs a year.
    var comingDay: String { self < .inDays(300) ? dayAndMonth : formatted(.dateTime.month(.wide).year()) }
}

/// "3 months ago" for the start of a line. In the middle of a sentence, use `ago`.
nonisolated func lastOpenedText(_ days: Int) -> String {
    let text = ago(days)
    return text.prefix(1).uppercased() + text.dropFirst()
}
