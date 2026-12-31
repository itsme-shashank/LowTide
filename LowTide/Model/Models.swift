import SwiftUI

nonisolated enum Screen: String, CaseIterable, Identifiable, Sendable {
    case overview, storage, cleanup, developer, apps, performance, history

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .storage: "Storage"
        case .cleanup: "Cleanup"
        case .developer: "Developer and AI"
        case .apps: "Apps"
        case .performance: "Performance"
        case .history: "History"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "water.waves"
        case .storage: "internaldrive"
        case .cleanup: "bubbles.and.sparkles"
        case .developer: "hammer"
        case .apps: "square.grid.2x2"
        case .performance: "gauge.with.dots.needle.50percent"
        case .history: "clock.arrow.circlepath"
        }
    }

    /// Every section has its own sea colour.
    var hue: Hue {
        switch self {
        case .overview: .ocean
        case .storage: .coral
        case .cleanup: .lagoon
        case .developer: .violet
        case .apps: .rose
        case .performance: .kelp
        case .history: .amber
        }
    }
}

nonisolated enum StorageTab: String, CaseIterable, Identifiable, Sendable {
    case map = "Map"
    case grew = "What grew"
    case files = "Large and old files"
    var id: Self { self }
}

nonisolated enum AppsTab: String, CaseIterable, Identifiable, Sendable {
    case installed = "Installed"
    case unused = "Not used lately"
    case updates = "Updates"
    case startup = "Startup items"
    var id: Self { self }
}

nonisolated enum MemoryRange: String, CaseIterable, Identifiable, Sendable {
    case day = "24 hours", week = "7 days", month = "30 days"
    var id: Self { self }
    var hours: Double {
        switch self {
        case .day: 24
        case .week: 168
        case .month: 720
        }
    }
    /// Seconds between two points on the chart.
    var step: Int {
        switch self {
        case .day: 600
        case .week: 3600
        case .month: 4 * 3600
        }
    }
}

/// A folder LowTide must never touch.
nonisolated struct ProtectedFolder: Identifiable, Hashable, Sendable {
    let path: String
    var bytes: Int64
    var id: String { path }
}

// MARK: - How engine types look

nonisolated extension Safety {
    var label: String {
        switch self {
        case .comesBack: "Comes back by itself"
        case .canPutBack: "Can be put back"
        case .staysInCloud: "Stays in iCloud"
        case .goneForGood: "Gone for good"
        case .neverTouched: "Never touched"
        }
    }

    var symbol: String {
        switch self {
        case .comesBack: "arrow.clockwise"
        case .canPutBack: "arrow.uturn.backward"
        case .staysInCloud: "icloud"
        case .goneForGood: "exclamationmark.triangle.fill"
        case .neverTouched: "lock.fill"
        }
    }

    var color: Color {
        switch self {
        case .comesBack: Tide.good
        case .canPutBack, .staysInCloud: Tide.link
        case .goneForGood: Tide.warning
        case .neverTouched: .secondary
        }
    }
}

nonisolated extension Readings {
    var memoryShare: Double { Double(memoryUsed) / Double(max(1, memoryTotal)) }

    /// "of 16 GB, not short"
    var memoryNote: String {
        let state = switch pressure {
        case .normal: "not short"
        case .high: "getting short"
        case .critical: "running out"
        }
        return "of \(Int((Double(memoryTotal) / 1_073_741_824).rounded())) GB, \(state)"
    }

    var processorNote: String { "\(processor < 30 ? "Quiet" : processor < 70 ? "Working" : "Very busy"), \(cores) cores" }

    var temperatureNote: String {
        guard let temperature else { return "" }
        return temperature < 75 ? "Normal" : temperature < 95 ? "Warm" : "Hot, so the Mac slows down"
    }
}

nonisolated extension Readings.Battery {
    var symbol: String {
        if isPluggedIn { return "battery.100percent.bolt" }
        return switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    var note: String {
        if let minutes, minutes < 24 * 60 { return "\(minutes / 60):\(String(format: "%02d", minutes % 60)) \(isCharging ? "until full" : "left")" }
        if let health, let cycles { return "Health \(health)%, \(count(cycles, "cycle"))" }
        return isCharging ? "Charging" : isPluggedIn ? "Plugged in" : "On battery"
    }
}

/// A colour and a symbol for an app, used in charts and when its own icon can't be found.
nonisolated enum AppLook {
    private static let known: [String: (symbol: String, hue: Hue)] = [
        "com.google.Chrome": ("globe", .coral), "com.apple.dt.Xcode": ("hammer.fill", .ocean), "com.docker.docker": ("shippingbox.fill", .lagoon), "com.tinyspeck.slackmacgap": ("number", .violet),
        "com.figma.Desktop": ("scribble.variable", .rose), "com.spotify.client": ("music.note", .kelp), "com.valvesoftware.steam": ("gamecontroller.fill", .stone), "com.apple.garageband10": ("guitars.fill", .amber),
        "com.apple.iMovieApp": ("star.fill", .violet), "com.apple.iWork.Keynote": ("play.rectangle.fill", .ocean), "us.zoom.xos": ("video.fill", .ocean), "com.apple.Photos": ("photo.fill", .coral),
        "com.apple.Safari": ("safari.fill", .ocean), "macos": ("apple.logo", .stone),
    ]

    static func symbol(_ id: String) -> String { known[id]?.symbol ?? (id.hasPrefix("tool:") ? "terminal.fill" : "app.fill") }

    /// Always the same for the same app.
    static func hue(_ id: String) -> Hue {
        if let hue = known[id]?.hue { return hue }
        let palette: [Hue] = [.ocean, .coral, .lagoon, .amber, .violet, .kelp, .rose]
        return palette[id.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % palette.count]
    }

    /// Different colours for the apps that share a chart. An app keeps its colour as long as the same apps are shown.
    static func hues(_ ids: [String]) -> [String: Hue] {
        let palette: [Hue] = [.ocean, .coral, .lagoon, .amber, .violet, .kelp, .rose, .stone]
        var taken: [String: Hue] = [:]
        for id in ids.sorted() {
            let first = hue(id), start = palette.firstIndex(of: first) ?? 0
            taken[id] = (0..<palette.count).map { palette[(start + $0) % palette.count] }.first { !taken.values.contains($0) } ?? first
        }
        return taken
    }
}
