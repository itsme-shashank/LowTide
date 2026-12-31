import Foundation

/// A part of the disk with a plain name. Areas are the big pieces on the map and the lines in "What grew".
///
/// Every folder belongs to exactly one area: the closest one above it. So nothing is counted twice.
nonisolated struct Area: Sendable {
    let id: String
    let name: String
    let symbol: String
    let hue: Hue
    var paths: [String] = []
    let what: String
    var after = ""
    var safety = Safety.neverTouched
    var inside: [Area] = []

    static let all: [Area] = [
        Area(id: "photos", name: "Photos and videos", symbol: "photo.on.rectangle.angled", hue: .coral, paths: ["~/Pictures", "~/Movies"], what: "Your pictures, videos and photo libraries."),
        Area(id: "developer", name: "Developer and AI", symbol: "hammer.fill", hue: .violet, what: "Files made or downloaded by developer tools.", inside: [
            Area(id: "xcode", name: "Xcode and simulators", symbol: "hammer.fill", hue: .ocean, paths: ["~/Library/Developer", "/Library/Developer", "~/Library/Caches/com.apple.dt.Xcode"],
                 what: "Build files, simulators and support files for Xcode.", after: "Clean the parts that come back by themselves on the Developer screen."),
            Area(id: "android", name: "Android", symbol: "candybarphone", hue: .amber, paths: ["~/Library/Android", "~/.gradle", "~/.android", "~/Library/Caches/Google/AndroidStudio*", "~/Library/Application Support/Google/AndroidStudio*"],
                 what: "The Android SDK, Android Studio and Gradle downloads.", after: "Gradle downloads its files again on the next build."),
            Area(id: "docker", name: "Docker", symbol: "shippingbox.fill", hue: .lagoon, paths: ["~/Library/Containers/com.docker.docker", "~/.docker", "~/.orbstack", "~/.colima", "~/.lima"],
                 what: "Images, containers and databases used by Docker.", after: "Remove unused images on the Developer screen."),
            Area(id: "models", name: "AI models", symbol: "brain", hue: .violet, paths: ["~/.ollama", "~/.lmstudio", "~/.cache/lm-studio", "~/.cache/huggingface", "~/.cache/whisper", "~/Library/Application Support/nomic.ai"],
                 what: "Models you downloaded to run on this Mac.", after: "Remove the ones you don't use on the Developer screen."),
            Area(id: "agents", name: "AI coding tools", symbol: "terminal.fill", hue: .rose, paths: ["~/.claude", "~/.codex", "~/.cursor", "~/.gemini", "~/.copilot", "~/.cache/codex-runtimes", "~/Library/Application Support/Claude", "~/Library/Application Support/Cursor", "~/Library/Application Support/Codex"],
                 what: "Sessions, settings and downloads from tools like Claude Code, Codex and Cursor.", after: "Clean old sessions on the Developer screen."),
            Area(id: "packages", name: "Packages", symbol: "cube.box.fill", hue: .coral, paths: [
                "/opt/homebrew", "/usr/local", "~/Library/Caches/Homebrew", "~/.npm", "~/.nvm", "~/.bun", "~/.yarn", "~/Library/pnpm", "~/Library/Caches/Yarn", "~/Library/Caches/pip", "~/Library/Caches/CocoaPods", "~/.cocoapods",
                "~/.cache/uv", "~/.local/share/uv", "~/.pyenv", "~/.cargo", "~/.rustup", "~/go", "~/Library/Caches/go-build", "~/.m2", "~/.pub-cache", "~/.rbenv", "~/.gem", "~/miniconda3", "~/anaconda3", "~/Library/Caches/ms-playwright",
            ], what: "Tools and packages from Homebrew, npm, pip and others.", after: "Clean old downloads on the Developer screen."),
            Area(id: "java", name: "Java", symbol: "cup.and.saucer.fill", hue: .kelp, paths: ["~/Library/Java", "/Library/Java"], what: "Java versions installed for your tools."),
        ]),
        Area(id: "apps", name: "Applications", symbol: "square.grid.2x2.fill", hue: .ocean, paths: ["/Applications", "~/Applications"], what: "The apps on this Mac.", after: "Uninstall apps on the Apps screen, so their data goes too."),
        Area(id: "macos", name: "macOS", symbol: "apple.logo", hue: .stone, paths: ["/"], what: "macOS itself and the files it manages.", after: "LowTide never touches this."),
        Area(id: "documents", name: "Documents", symbol: "doc.fill", hue: .amber, paths: ["~/Documents"], what: "Your Documents folder."),
        Area(id: "desktop", name: "Desktop", symbol: "menubar.dock.rectangle", hue: .kelp, paths: ["~/Desktop"], what: "Files on your desktop."),
        Area(id: "downloads", name: "Downloads", symbol: "arrow.down.circle.fill", hue: .rose, paths: ["~/Downloads"], what: "Files you've downloaded."),
        Area(id: "music", name: "Music", symbol: "music.note", hue: .violet, paths: ["~/Music"], what: "Your music and audio projects."),
        Area(id: "icloud", name: "iCloud and cloud drives", symbol: "icloud.fill", hue: .ocean, paths: ["~/Library/Mobile Documents", "~/Library/CloudStorage"], what: "Copies of cloud files kept on this Mac.", after: "Free the space on the Cleanup screen. The files stay in iCloud."),
        Area(id: "backups", name: "iPhone backups", symbol: "iphone.gen3", hue: .amber, paths: ["~/Library/Application Support/MobileSync"], what: "Backups of your iPhone or iPad made on this Mac.", after: "Manage these in Finder with your iPhone connected."),
        Area(id: "messages", name: "Messages", symbol: "message.fill", hue: .kelp, paths: ["~/Library/Messages"], what: "Your messages and their photos.", after: "Remove large attachments in Messages."),
        Area(id: "mail", name: "Mail", symbol: "envelope.fill", hue: .violet, paths: ["~/Library/Mail"], what: "Your email and attachments.", after: "LowTide only offers copies of old attachments."),
        Area(id: "library", name: "App data", symbol: "tray.full.fill", hue: .lagoon, paths: ["~/Library"], what: "Settings, caches and data that apps store for you.", after: "Clear an app's data on the Apps screen."),
        Area(id: "home", name: "Your other folders", symbol: "house.fill", hue: .amber, paths: ["~"], what: "Everything else in your home folder."),
        Area(id: "people", name: "Other people", symbol: "person.2.fill", hue: .rose, paths: ["/Users"], what: "Home folders of other people on this Mac, and the shared folder.", after: "Only they can clean their own files."),
    ]

    /// Areas without the ones nested inside another.
    static let flat: [Area] = all.flatMap { $0.inside.isEmpty ? [$0] : $0.inside }

    static func named(_ id: String) -> Area? { (all + flat).first { $0.id == id } }
}

/// What LowTide knows about well-known folders.
nonisolated struct FolderFact: Sendable {
    var name: String?
    let symbol: String
    let what: String
    var after = ""
    /// The screen where something can be done about it.
    var action = StorageNode.Action.nothing

    static let known: [String: FolderFact] = [
        "~/Library/Caches": .init(name: "Caches", symbol: "archivebox.fill", what: "Files apps keep so they can open faster.", after: "Clean these on the Cleanup screen. Apps rebuild what they need.", action: .cleanup),
        "~/Library/Application Support": .init(name: "App support files", symbol: "puzzlepiece.extension.fill", what: "Data that apps need to work, such as projects, downloads and settings.", after: "Clear an app's data on the Apps screen.", action: .apps),
        "~/Library/Containers": .init(name: "Data inside apps", symbol: "shippingbox.fill", what: "Each app from the App Store keeps its data in its own box here.", after: "Clear an app's data on the Apps screen.", action: .apps),
        "~/Library/Group Containers": .init(name: "Data shared between apps", symbol: "square.stack.3d.up.fill", what: "Data that apps from the same maker share.", after: "Clear an app's data on the Apps screen.", action: .apps),
        "~/Library/Logs": .init(name: "Logs", symbol: "doc.text.fill", what: "Notes that apps write about what they did.", after: "Clean these on the Cleanup screen.", action: .cleanup),
        "~/Library/HTTPStorages": .init(name: "Saved web data", symbol: "network", what: "Small web files that apps keep, such as sign-ins."),
        "~/Library/WebKit": .init(name: "Web views in apps", symbol: "safari.fill", what: "Data from web pages shown inside apps."),
        "~/Library/Preferences": .init(name: "Settings", symbol: "gearshape.fill", what: "The settings of macOS and your apps."),
        "~/Library/Keychains": .init(name: "Passwords and keys", symbol: "key.fill", what: "Your saved passwords and certificates."),
        "~/Library/Metadata": .init(name: "Search index", symbol: "magnifyingglass", what: "Spotlight's index of your apps' contents."),
        "~/Library/Developer/Xcode": .init(name: "Xcode files", symbol: "hammer.fill", what: "Build files, archives and settings for Xcode."),
        "~/Library/Developer/CoreSimulator": .init(name: "Simulated iPhones", symbol: "iphone", what: "The apps and data on your simulated iPhones and iPads."),
        "/Library/Developer/CoreSimulator": .init(name: "Simulator versions", symbol: "iphone.gen3", what: "iOS versions downloaded for testing apps."),
        "/Library/Developer/CommandLineTools": .init(name: "Command line tools", symbol: "terminal.fill", what: "Apple's tools for building software."),
        "~/Library/Developer/Xcode/DerivedData": .init(name: "Build files", symbol: "hammer.fill", what: "Files Xcode makes while building your projects.", after: "Clean these on the Developer screen. Xcode makes them again.", action: .developer),
        "~/Library/Developer/Xcode/Archives": .init(name: "Archives", symbol: "archivebox.fill", what: "Finished builds, such as the ones you sent to the App Store.", after: "Manage these in Xcode, under Window and Organizer."),
        "/opt/homebrew": .init(name: "Homebrew", symbol: "mug.fill", what: "Tools installed with Homebrew.", after: "Remove tools with the brew uninstall command."),
        "/System": .init(name: "macOS downloads", symbol: "arrow.down.circle.fill", what: "Voices, dictionaries, wallpapers and models that macOS downloaded."),
        "/private": .init(name: "Temporary system files", symbol: "clock.fill", what: "Files that macOS and apps use while they run."),
        "/Library": .init(name: "Shared files", symbol: "person.2.fill", what: "Files that apps share between everyone on this Mac."),
        "~/.cache": .init(name: "Tool caches", symbol: "archivebox.fill", what: "Files that command line tools keep to work faster."),
        "~/.vscode": .init(name: "VS Code extensions", symbol: "puzzlepiece.extension.fill", what: "Extensions you added to Visual Studio Code.", after: "Remove the ones you don't use in Visual Studio Code."),
        "~/Library/Mobile Documents": .init(name: "iCloud", symbol: "icloud.fill", what: "Your iCloud Drive, and files that apps keep in iCloud.", after: "Free the space on the Cleanup screen. The files stay in iCloud.", action: .cleanup),
        "~/Library/Mobile Documents/com~apple~CloudDocs": .init(name: "iCloud Drive", symbol: "icloud.fill", what: "The files in your iCloud Drive.", after: "Free the space on the Cleanup screen. The files stay in iCloud.", action: .cleanup),
        "~/Library/CloudStorage": .init(name: "Other cloud drives", symbol: "cloud.fill", what: "Files from Google Drive, OneDrive, Dropbox and others.", after: "Free the space in their own apps. Deleting a file here deletes it everywhere."),
        "/Users/Shared": .init(name: "Shared folder", symbol: "person.2.fill", what: "Files for everyone who uses this Mac."),
    ]
}

/// What a file is, going by the end of its name.
nonisolated enum FileKind: String, CaseIterable, Sendable, Codable {
    case video = "Video", audio = "Audio", image = "Picture", archive = "Archive", installer = "Installer", diskImage = "Disk image", machine = "Virtual machine", document = "Document", data = "Data", app = "App", model = "AI model", other = "File"

    private static let endings: [FileKind: Set<String>] = [
        .video: ["mov", "mp4", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "wmv", "flv", "mpg", "mpeg", "braw", "r3d", "fcpbundle", "imovielibrary", "prproj", "drp", "tvlibrary"],
        .audio: ["wav", "mp3", "m4a", "aif", "aiff", "flac", "aac", "ogg", "logicx", "band", "als", "caf", "musiclibrary"],
        .image: ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif", "psd", "psb", "ai", "raw", "dng", "cr2", "cr3", "nef", "arw", "svg", "webp", "xcf", "afphoto", "photoslibrary", "lrdata", "lrcat"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "cpgz", "xcarchive", "jar", "aar"],
        .installer: ["dmg", "pkg", "mpkg", "xip", "ipsw", "apk", "aab", "ipa", "exe", "msi"],
        .diskImage: ["iso", "img", "cdr", "toast", "sparsebundle", "sparseimage"],
        .machine: ["utm", "pvm", "vmwarevm", "vmdk", "qcow2", "vdi", "vhd"],
        .document: ["pdf", "doc", "docx", "ppt", "pptx", "key", "xls", "xlsx", "numbers", "pages", "epub", "txt", "rtf", "fig", "sketch", "indd", "blend"],
        .data: ["csv", "json", "sqlite", "db", "parquet", "sql", "log", "bin", "dat", "npy", "h5", "arrow", "mbox", "bak", "jsonl", "xml"],
        .app: ["app"], .model: ["gguf", "safetensors", "pt", "pth", "onnx", "mlmodel", "mlpackage", "ggml"],
    ]

    static func of(_ name: String) -> FileKind {
        let ending = name.fileExtension
        return ending.isEmpty ? .other : endings.first { $0.value.contains(ending) }?.key ?? .other
    }

    var symbol: String {
        switch self {
        case .video: "film.fill"
        case .audio: "waveform"
        case .image: "photo.fill"
        case .archive: "doc.zipper"
        case .installer: "shippingbox.fill"
        case .diskImage: "opticaldisc.fill"
        case .machine: "desktopcomputer"
        case .document: "doc.text.fill"
        case .data: "tablecells.fill"
        case .app: "app.fill"
        case .model: "brain"
        case .other: "doc.fill"
        }
    }

    var hue: Hue {
        switch self {
        case .video: .amber
        case .audio: .rose
        case .image: .coral
        case .archive, .model: .violet
        case .installer, .diskImage, .app: .ocean
        case .machine: .lagoon
        case .document, .data: .kelp
        case .other: .stone
        }
    }

    /// "A video", for sentences.
    var sentence: String {
        switch self {
        case .image: "A picture file"
        case .archive, .installer, .audio, .app, .model: "An \(rawValue == "App" || rawValue == "AI model" ? rawValue : rawValue.lowercased()) file"
        case .diskImage: "A disk image"
        case .other: "A file"
        default: "A \(rawValue.lowercased()) file"
        }
    }
}
