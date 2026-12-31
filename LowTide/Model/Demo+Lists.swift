import Foundation

// Made-up cleanup lists and a made-up disk. See Demo.swift.
nonisolated extension Demo {
    static func item(_ name: String, _ note: String, _ gb: Double, on isOn: Bool = false, lock: String? = nil) -> JunkItem {
        JunkItem(id: name + note, name: name, note: note, bytes: bytes(gb), isOn: isOn, lock: lock, removal: .trash([]))
    }

    static func piece(id: String, name: String, symbol: String, hue: Hue, gb: Double, isForgotten: Bool = false, what: String = "", after: String = "", safety: Safety = .canPutBack, children: [StorageNode] = []) -> StorageNode {
        let isLeaf = children.isEmpty
        return StorageNode(
            id: id, name: name, symbol: symbol, hue: hue, bytes: bytes(gb),
            forgotten: isLeaf ? (isForgotten ? bytes(gb) : 0) : children.reduce(0) { $0 + $1.forgotten }, comesBack: isLeaf ? (safety == .comesBack ? bytes(gb) : 0) : children.reduce(0) { $0 + $1.comesBack },
            path: isLeaf && safety != .neverTouched ? id : nil, what: what, after: after, safety: safety, action: !isLeaf ? .nothing : safety == .canPutBack ? .trash : safety == .comesBack ? .cleanup : safety == .goneForGood ? .developer : .nothing,
            children: children, canOpen: !isLeaf
        )
    }

    static let everyday: [JunkGroup] = [
        JunkGroup(
            id: "caches", name: "App caches", symbol: "archivebox", hue: .ocean,
            what: "Files apps keep so they can open faster, like recently played music and page thumbnails.",
            after: "Apps rebuild what they need. The first launch may be a little slower.",
            safety: .comesBack,
            isSuggested: true,
            items: [
                item("Spotify", "Recently played music", 2.9, on: true),
                item("Google Chrome", "Saved pages and images", 1.7, on: true),
                item("Slack", "Images and file previews", 1.1, on: true),
                item("Figma", "Offline copies of open files", 0.9, on: true),
                item("Discord", "Images and video previews", 0.8, on: true),
                item("41 other apps", "Small caches", 1.0, on: true),
            ]
        ),
        JunkGroup(
            id: "installers", name: "Old installers", symbol: "shippingbox", hue: .amber,
            what: "Installer files in Downloads for apps you've already installed.",
            after: "The apps keep working. You can download an installer again.",
            safety: .canPutBack,
            isSuggested: true,
            items: [
                item("Xcode_26.4.xip", "Xcode 27.3 is installed", 3.1, on: true),
                item("ubuntu-24.04-arm64.iso", "Last opened 10 months ago", 1.9, on: true),
                item("Docker.dmg", "Docker is installed", 0.6, on: true),
                item("Figma-arm64.dmg", "Figma is installed", 0.2, on: true),
                item("19 more installers", "All already installed", 0.4, on: true),
            ]
        ),
        JunkGroup(
            id: "leftovers", name: "Leftovers from deleted apps", symbol: "puzzlepiece.extension", hue: .coral,
            what: "Settings and data from apps that are no longer on this Mac.",
            after: "If you reinstall one of these apps, it starts fresh.",
            safety: .canPutBack,
            isSuggested: true,
            items: [
                item("Sketch", "Removed 7 months ago", 1.4, on: true),
                item("Evernote", "Removed over a year ago", 0.9, on: true),
                item("Skype", "Removed over a year ago", 0.5, on: true),
                item("6 other apps", "Small leftovers", 0.3, on: true),
            ]
        ),
        JunkGroup(
            id: "logs", name: "Logs and crash reports", symbol: "doc.text", hue: .stone,
            what: "Notes that apps and macOS write about what they did.",
            after: "Nothing changes. New logs are written as needed.",
            safety: .comesBack,
            isSuggested: true,
            items: [
                item("App logs", "38 apps", 0.4, on: true),
                item("Crash reports", "112 reports", 0.3, on: true),
                item("System logs", "Older than 30 days", 0.2, on: true),
            ]
        ),
        JunkGroup(
            id: "icloud", name: "iCloud files kept on this Mac", symbol: "icloud.and.arrow.down", hue: .lagoon,
            what: "Files that are safely in iCloud and also take up space here.",
            after: "They stay in iCloud and download again when you open them.",
            safety: .staysInCloud,
            items: [
                item("Videos", "Not opened for 5 months", 6.8),
                item("Old projects", "Not opened for 9 months", 3.1),
                item("Scans", "Not opened for over a year", 1.5),
            ]
        ),
        JunkGroup(
            id: "duplicates", name: "Duplicates", symbol: "square.on.square", hue: .violet,
            what: "Files with exactly the same contents. One copy is always kept.",
            after: "The extra copies go. Sizes show the space you really get back.",
            safety: .canPutBack,
            items: [
                item("IMG_4410.mov", "3 copies in Pictures and Downloads", 2.4),
                item("Keynote export.mov", "2 copies in Documents", 1.6),
                item("Logo pack final.zip", "2 copies in Downloads", 0.9),
                item("26 more sets", "Small files", 0.8),
            ]
        ),
        JunkGroup(
            id: "photos", name: "Similar photos", symbol: "photo.stack", hue: .rose,
            what: "Shots that look nearly the same, like bursts. You choose which to keep.",
            after: "Photos you remove go to Recently Deleted in Photos for 30 days.",
            safety: .canPutBack,
            items: [
                item("Birthday", "22 similar shots", 0.9),
                item("Beach sunset", "14 similar shots", 0.6),
                item("31 more sets", "Two to eight shots each", 1.1),
            ]
        ),
        JunkGroup(
            id: "mail", name: "Mail attachments", symbol: "paperclip", hue: .kelp,
            what: "Copies of attachments you've opened in Mail.",
            after: "The originals stay in your messages.",
            safety: .comesBack,
            items: [
                item("Opened over a year ago", "640 files", 1.2),
                item("Opened this year", "210 files", 0.6),
            ]
        ),
        JunkGroup(
            id: "browser", name: "Browser data", symbol: "safari", hue: .ocean,
            what: "History, cookies and saved pages from your browsers. Bookmarks and passwords are never included.",
            after: "You'll be signed out of some websites.",
            safety: .goneForGood,
            items: [
                item("Google Chrome", "History and cookies", 0.7),
                item("Safari", "History and cookies", 0.5),
            ]
        ),
        JunkGroup(
            id: "trash", name: "Trash", symbol: "trash", hue: .coral,
            what: "Things you've already thrown away.",
            after: "Emptying the Trash can't be undone.",
            safety: .goneForGood,
            items: [
                item("Movie exports", "In the Trash for 40 days", 2.9),
                item("318 other items", "In the Trash for up to 90 days", 1.4),
            ]
        ),
    ]

    static let developer: [JunkGroup] = [
        JunkGroup(
            id: "xcode", name: "Xcode build files", symbol: "hammer", hue: .ocean,
            what: "Files Xcode makes while building your projects (DerivedData).",
            after: "Xcode makes them again. The next build of each project takes longer.",
            safety: .comesBack,
            isSuggested: true,
            items: [
                item("Storefront", "Last built 3 weeks ago", 4.1, on: true),
                item("Weather widget", "Last built 2 months ago", 2.6, on: true),
                item("5 other projects", "Last built 3 to 11 months ago", 3.1, on: true),
            ]
        ),
        JunkGroup(
            id: "android", name: "Android and Gradle", symbol: "candybarphone", hue: .kelp,
            what: "Downloaded libraries and old build caches for Android projects.",
            after: "Gradle downloads them again on the next build.",
            safety: .comesBack,
            isSuggested: true,
            items: [
                item("Downloaded libraries", "~/.gradle/caches", 4.2, on: true),
                item("Old build caches", "Three Gradle versions you no longer use", 2.2, on: true),
            ]
        ),
        JunkGroup(
            id: "packages", name: "Package downloads", symbol: "cube.box", hue: .amber,
            what: "Copies of packages kept by npm, Homebrew, pip and CocoaPods.",
            after: "They download again when a project needs them.",
            safety: .comesBack,
            isSuggested: true,
            items: [
                item("npm", "~/.npm", 1.9, on: true),
                item("Homebrew", "Old downloads", 1.6, on: true),
                item("pip and uv", "Python packages", 0.8, on: true),
                item("CocoaPods", "Cached specs", 0.6, on: true),
            ]
        ),
        JunkGroup(
            id: "models", name: "AI models", symbol: "brain", hue: .violet,
            what: "Language models you downloaded to run on this Mac.",
            after: "Download them again from Ollama or LM Studio if you need them.",
            safety: .canPutBack,
            items: [
                item("Qwen 3 14B", "Ollama, not used for 4 months", 9.3),
                item("Gemma 3 12B", "LM Studio, not used for 6 months", 8.2),
                item("Llama 3.2 11B", "Ollama, used last week", 5.3),
            ]
        ),
        JunkGroup(
            id: "docker", name: "Docker", symbol: "shippingbox", hue: .lagoon,
            what: "Images and build cache that no container is using.",
            after: "Docker removes these itself, so they can't go to the Trash.",
            safety: .goneForGood,
            items: [
                item("Unused images", "11 images", 9.1),
                item("Build cache", "Older than 30 days", 3.1),
                item("Volumes", "These can hold your databases", 3.5, lock: "LowTide never removes this."),
            ]
        ),
        JunkGroup(
            id: "simulators", name: "iPhone simulators", symbol: "iphone", hue: .rose,
            what: "iOS versions used to test apps in Xcode.",
            after: "Xcode removes these itself, so they can't go to the Trash. You can download them again.",
            safety: .goneForGood,
            items: [
                item("iOS 26.5", "Not used for 4 months", 8.1),
                item("iOS 27.0", "In use", 7.3, lock: "A simulator with this version is open."),
            ]
        ),
        JunkGroup(
            id: "projects", name: "Old project folders", symbol: "folder", hue: .coral,
            what: "Dependency folders (node_modules) in projects you haven't opened for 6 months.",
            after: "Your code stays. Run the install command to get them back.",
            safety: .comesBack,
            items: [
                item("portfolio-2024", "Opened 14 months ago", 2.2),
                item("shop-prototype", "Opened 8 months ago", 1.9),
                item("9 more projects", "Opened 6 to 20 months ago", 3.8),
            ]
        ),
        JunkGroup(
            id: "agents", name: "AI coding tools", symbol: "terminal", hue: .stone,
            what: "Old sessions and caches from Claude Code, Codex and Cursor.",
            after: "You lose the history of old sessions, not your code.",
            safety: .canPutBack,
            items: [
                item("Claude Code", "Sessions older than 90 days", 0.9),
                item("Codex", "Finished work folders", 0.8),
                item("Cursor", "Caches", 0.6),
            ]
        ),
    ]

    // MARK: Disk map

    static let disk = piece(
        id: "/", name: "Macintosh HD", symbol: "internaldrive.fill", hue: .ocean, gb: 412.6,
        what: "Everything on this Mac's disk.",
        children: [
            piece(id: "/photos", name: "Photos and videos", symbol: "photo.on.rectangle.angled", hue: .coral, gb: 104.2, what: "Your Photos library and movie files.", children: [
                piece(id: "/photos/library", name: "Photos library", symbol: "photo.fill", hue: .rose, gb: 71.5, what: "Every photo and video in the Photos app.", after: "Don't remove this here. Use Photos to delete pictures.", safety: .neverTouched),
                piece(id: "/photos/movies", name: "Movies", symbol: "film.fill", hue: .amber, gb: 27.3, isForgotten: true, what: "Video files in your Movies folder. Most haven't been opened in over a year.", after: "You can put them back for 7 days."),
                piece(id: "/photos/recordings", name: "Screen recordings", symbol: "record.circle", hue: .ocean, gb: 5.4, what: "Recordings of your screen.", after: "You can put them back for 7 days."),
            ]),
            piece(id: "/developer", name: "Developer and AI", symbol: "hammer.fill", hue: .violet, gb: 96.4, what: "Files made or downloaded by developer tools.", children: [
                piece(id: "/developer/xcode", name: "Xcode and simulators", symbol: "hammer.fill", hue: .ocean, gb: 41.2, what: "Build files, simulators and support files for Xcode.", after: "Most of it comes back when you build again.", safety: .comesBack, children: [
                    piece(id: "/developer/xcode/sim265", name: "iOS 26.5 simulator", symbol: "iphone", hue: .amber, gb: 8.1, what: "An iPhone version for testing apps. Not used for 4 months.", after: "It can't go to the Trash. You can download it again.", safety: .goneForGood),
                    piece(id: "/developer/xcode/build", name: "Build files", symbol: "hammer.fill", hue: .ocean, gb: 9.8, what: "Files Xcode makes while building your projects.", after: "Xcode makes them again.", safety: .comesBack),
                    piece(id: "/developer/xcode/sim270", name: "iOS 27.0 simulator", symbol: "iphone", hue: .violet, gb: 7.3, what: "The iPhone version you're testing with now.", after: "You can download it again.", safety: .goneForGood),
                    piece(id: "/developer/xcode/support", name: "Device support", symbol: "cable.connector", hue: .lagoon, gb: 6.1, isForgotten: true, what: "Files for iPhones you connected in the past.", after: "They come back when you connect that iPhone.", safety: .comesBack),
                    piece(id: "/developer/xcode/archives", name: "Archives", symbol: "archivebox.fill", hue: .coral, gb: 5.4, isForgotten: true, what: "Finished builds you sent to the App Store.", after: "Keep them if you still need crash reports for old versions."),
                    piece(id: "/developer/xcode/other", name: "Other", symbol: "ellipsis.circle.fill", hue: .stone, gb: 4.5, what: "Documentation and smaller Xcode files.", after: "They come back when needed.", safety: .comesBack),
                ]),
                piece(id: "/developer/models", name: "AI models", symbol: "brain", hue: .violet, gb: 22.8, what: "Language models for Ollama and LM Studio.", after: "You can download them again."),
                piece(id: "/developer/docker", name: "Docker", symbol: "shippingbox.fill", hue: .lagoon, gb: 15.7, what: "Images, containers and databases used by Docker.", after: "Remove unused images from the Developer screen.", safety: .goneForGood),
                piece(id: "/developer/android", name: "Android", symbol: "candybarphone", hue: .amber, gb: 11.8, isForgotten: true, what: "The Android SDK and Gradle downloads.", after: "Gradle downloads its files again on the next build.", safety: .comesBack),
                piece(id: "/developer/packages", name: "Packages", symbol: "cube.box.fill", hue: .coral, gb: 4.9, what: "Copies of packages kept by npm, Homebrew and pip.", after: "They download again when needed.", safety: .comesBack),
            ]),
            piece(id: "/apps", name: "Applications", symbol: "square.grid.2x2.fill", hue: .ocean, gb: 78.9, what: "Your apps, including the data that games and tools store with them.", children: [
                piece(id: "/apps/steam", name: "Steam", symbol: "gamecontroller.fill", hue: .violet, gb: 22.6, what: "Steam and three installed games. Last opened 7 months ago.", after: "You can install games again. Most saves are kept by Steam."),
                piece(id: "/apps/xcode", name: "Xcode", symbol: "hammer.fill", hue: .ocean, gb: 17.8, what: "Apple's app for building apps.", after: "You can download it again from the App Store."),
                piece(id: "/apps/other", name: "46 other apps", symbol: "square.stack.3d.up.fill", hue: .stone, gb: 17.0, what: "Smaller apps.", after: "See each one on the Apps screen."),
                piece(id: "/apps/garageband", name: "GarageBand", symbol: "guitars.fill", hue: .amber, gb: 9.4, isForgotten: true, what: "GarageBand and its sound library. Last opened 14 months ago.", after: "You can download it again from the App Store."),
                piece(id: "/apps/office", name: "Office apps", symbol: "doc.richtext.fill", hue: .coral, gb: 8.2, what: "Word, Excel and PowerPoint.", after: "You can install them again."),
                piece(id: "/apps/imovie", name: "iMovie", symbol: "star.fill", hue: .rose, gb: 3.9, what: "Apple's video editor. Last opened 11 months ago.", after: "You can download it again from the App Store."),
            ]),
            piece(id: "/system", name: "macOS", symbol: "apple.logo", hue: .stone, gb: 40.4, what: "macOS itself and files it manages.", after: "LowTide never touches this.", safety: .neverTouched),
            piece(id: "/documents", name: "Documents", symbol: "doc.fill", hue: .amber, gb: 38.6, what: "Your documents and projects.", children: [
                piece(id: "/documents/projects", name: "Projects", symbol: "folder.fill", hue: .ocean, gb: 24.9, what: "Code and design projects. 7.9 GB is old dependency folders.", after: "You can put them back for 7 days."),
                piece(id: "/documents/client", name: "Client work", symbol: "briefcase.fill", hue: .amber, gb: 9.1, isForgotten: true, what: "Files from finished client projects.", after: "You can put them back for 7 days."),
                piece(id: "/documents/pdf", name: "PDFs and scans", symbol: "doc.text.fill", hue: .coral, gb: 4.6, what: "Letters, bills and scanned papers.", after: "You can put them back for 7 days."),
            ]),
            piece(id: "/library", name: "App data", symbol: "tray.full.fill", hue: .lagoon, gb: 34.3, what: "Settings, caches and messages that apps store for you.", children: [
                piece(id: "/library/other", name: "Other app data", symbol: "puzzlepiece.extension.fill", hue: .stone, gb: 9.5, what: "Data from 112 apps.", after: "Remove an app on the Apps screen to clear its data."),
                piece(id: "/library/caches", name: "Caches", symbol: "archivebox.fill", hue: .ocean, gb: 8.4, what: "Files apps keep so they can open faster.", after: "Apps rebuild what they need.", safety: .comesBack),
                piece(id: "/library/messages", name: "Messages", symbol: "message.fill", hue: .kelp, gb: 7.2, what: "Your messages and their photos.", after: "LowTide never touches this.", safety: .neverTouched),
                piece(id: "/library/mail", name: "Mail", symbol: "envelope.fill", hue: .violet, gb: 6.1, what: "Your email and attachments.", after: "LowTide only offers copies of old attachments.", safety: .neverTouched),
                piece(id: "/library/leftovers", name: "Leftovers", symbol: "wind", hue: .coral, gb: 3.1, isForgotten: true, what: "Data from apps you've deleted.", after: "You can put it back for 7 days."),
            ]),
            piece(id: "/downloads", name: "Downloads", symbol: "arrow.down.circle.fill", hue: .rose, gb: 19.8, what: "Files you've downloaded.", children: [
                piece(id: "/downloads/lisbon", name: "Lisbon trip raw.mov", symbol: "film.fill", hue: .amber, gb: 8.9, isForgotten: true, what: "A video file. Last opened over a year ago.", after: "You can put it back for 7 days."),
                piece(id: "/downloads/installers", name: "Old installers", symbol: "shippingbox.fill", hue: .ocean, gb: 6.2, what: "23 installers for apps you already have.", after: "The apps keep working."),
                piece(id: "/downloads/zip", name: "Client archive 2023.zip", symbol: "doc.zipper", hue: .violet, gb: 4.7, isForgotten: true, what: "A compressed folder. Last opened 2 years ago.", after: "You can put it back for 7 days."),
            ]),
        ]
    )
}
