import Foundation
import Testing

struct MapTests {
    let space = DiskSpace(capacity: 500_000_000, free: 100_000_000, available: 120_000_000, dataUsed: 300_000_000)

    func filled() throws -> FakeMac {
        let mac = try FakeMac()
        try mac.app("Editor", "com.maker.editor", isFromStore: true)
        try mac.file("/Applications/Editor.app/Contents/Resources/big.bin", kb: 9000)
        try mac.file("~/Applications/Small.app/Contents/x", kb: 2000)
        try mac.file("~/Documents/Projects/plan.pdf", kb: 3000, changed: 20)
        try mac.file("~/Documents/notes.txt", kb: 10)
        try mac.file("~/Movies/old trip.mov", kb: 8000, changed: 500)
        try mac.file("~/Pictures/Photos Library.photoslibrary/originals/1.heic", kb: 6000)
        try mac.file("~/Library/Developer/Xcode/DerivedData/App-x/a.o", kb: 5000)
        try mac.file("~/Library/Caches/com.maker.editor/a", kb: 4000)
        try mac.file("~/Library/Application Support/Editor/b", kb: 2500)
        try mac.file("~/.npm/_cacache/x", kb: 1500)
        try mac.file("~/Sites/index.html", kb: 1200)
        try mac.file("/Users/Shared/shared.bin", kb: 1100)
        try mac.file("/Users/someone/Documents/theirs.bin", kb: 1300)
        try mac.file("/Library/Fonts/font.ttf", kb: 1400)
        return mac
    }

    func child(_ name: String, _ node: StorageNode) throws -> StorageNode { try #require(node.children.first { $0.name == name }, "\(name) in \(node.children.map(\.name))") }

    @Test func everyByteIsInExactlyOnePlace() throws {
        let mac = try filled(), look = mac.look(), builder = MapBuilder(look, space: space), root = builder.root()
        // Areas, the system volumes and what's hidden add up to everything that's in use.
        #expect(root.bytes == space.occupied)
        #expect(builder.areaTotals().values.reduce(0) { $0 + $1.bytes } == look.tree.totals[0].bytes + space.systemUsed)
        func check(_ node: StorageNode, _ depth: Int) {
            guard node.canOpen, depth < 6 else { return }
            let open = builder.opened(node)
            #expect(open.children.reduce(0) { $0 + $1.bytes } == node.bytes, "\(node.id)")
            open.children.forEach { check($0, depth + 1) }
        }
        check(root, 0)
        #expect(Set(root.children.map(\.id)).count == root.children.count)
    }

    @Test func putsFoldersInTheRightArea() throws {
        let mac = try filled(), builder = MapBuilder(mac.look(), space: space), root = builder.root()
        #expect(try child("Developer and AI", root).children.map(\.name) == ["Xcode and simulators", "Packages"])
        #expect(try child("Photos and videos", root).children.map(\.name) == ["Movies", "Pictures"])
        #expect(try child("Applications", root).children.map(\.name) == ["Editor", "Small"])
        #expect(try child("Your other folders", root).children.map(\.name) == ["Sites"])
        #expect(try child("Other people", root).children.map(\.name) == ["someone", "Shared folder"])
        let library = builder.opened(try child("App data", root))
        #expect(library.children.map(\.name).contains("Caches") && !library.children.map(\.name).contains("Developer"))
        let support = builder.opened(try child("App support files", library))
        #expect(support.children.first?.name == "Editor" && support.children.first?.what.hasPrefix("Data kept by Editor") == true)
    }

    @Test func saysWhatCanBeRemoved() throws {
        let mac = try filled(), look = mac.look()
        let builder = MapBuilder(look, space: space, returning: Everyday.caches(look).items.flatMap { $0.removal.targets } + DeveloperTools.xcode(look).items.flatMap { $0.removal.targets })
        let root = builder.root()
        let movies = builder.opened(try child("Movies", builder.opened(try child("Photos and videos", root))))
        let trip = try child("old trip.mov", movies)
        #expect(trip.action == .trash && trip.safety == .canPutBack && trip.forgotten == trip.bytes && movies.forgotten == trip.bytes)
        let library = try child("Photos Library", builder.opened(try child("Pictures", builder.opened(try child("Photos and videos", root)))))
        #expect(library.action == .nothing && library.safety == .neverTouched && !library.canOpen)
        #expect(try child("Editor", builder.opened(try child("Applications", root))).action == .apps)
        #expect(try child("Sites", builder.opened(try child("Your other folders", root))).action == .trash)
        let caches = try child("Caches", builder.opened(try child("App data", root)))
        #expect(caches.safety == .comesBack && caches.action == .cleanup)
        #expect(root.comesBack > 8_900_000 && root.comesBack < 9_100_000)
        #expect(try child("macOS", root).children.allSatisfy { $0.action == .nothing })
    }

    @Test func pointsToTheScreenThatCanHelp() throws {
        let mac = try FakeMac()
        try mac.app("Editor", "com.example.editor")
        try mac.file("~/Library/Application Support/Editor/projects.db", kb: 900)
        try mac.file("~/Library/Keychains/login.keychain-db", kb: 900)
        try mac.file("~/Library/Mobile Documents/com~apple~CloudDocs/Videos/trip.mov", kb: 900)
        try mac.file("~/Library/Mobile Documents/com~apple~CloudDocs/plan.pdf", kb: 1900)
        let builder = MapBuilder(mac.look(), space: space), root = builder.root(), data = builder.opened(try child("App data", root))
        let editor = try child("Editor", builder.opened(try child("App support files", data)))
        #expect(editor.action == .apps && editor.after == "Clear the data of Editor on the Apps screen.")
        #expect(try child("Passwords and keys", data).action == .nothing)
        let drive = builder.opened(try child("iCloud Drive", builder.opened(try child("iCloud and cloud drives", root))))
        #expect(drive.action == .cleanup && drive.children.map(\.name).sorted() == ["Videos", "plan.pdf"])
        #expect(drive.children.allSatisfy { $0.action == .cleanup && $0.after.hasSuffix("The files stay in iCloud.") })
    }

    @Test func bundlesSmallThingsAndCanOpenThem() throws {
        let mac = try FakeMac()
        for i in 0..<60 { try mac.file("~/Documents/Folder \(i)/file.bin", kb: 100 + i * 10) }
        let builder = MapBuilder(mac.look(), space: space)
        let documents = builder.opened(try child("Documents", builder.root()))
        #expect(documents.children.count == MapBuilder.outer)
        let rest = try #require(documents.children.first { $0.id.hasPrefix("rest:") })
        #expect(rest.name == "47 smaller items" && rest.canOpen)
        let more = builder.opened(rest)
        #expect(more.children.count == MapBuilder.outer && more.children.reduce(0) { $0 + $1.bytes } == rest.bytes)
        #expect(Set(more.children.map(\.id)).isDisjoint(with: documents.children.filter { $0.id != rest.id }.map(\.id)))
    }

    @Test func pointsAtMissingAccess() throws {
        let mac = try filled()
        let root = MapBuilder(mac.look(hasFullAccess: false), space: space).root()
        #expect(try child("Hidden from LowTide", root).action == .access)
        #expect(MapBuilder(mac.look(), space: space).root().children.contains { $0.name == "Hidden by macOS" && $0.action == .nothing })
    }

    @Test func everyAreaAndKindHasWords() {
        #expect(Set((Area.all + Area.flat).map(\.id)).count == Area.all.count + Area.flat.filter { flat in !Area.all.contains { $0.id == flat.id } }.count)
        for area in Area.all + Area.flat { #expect(!area.what.isEmpty && area.what.hasSuffix(".")) }
        #expect(FileKind.of("Trip.MOV") == .video && FileKind.of("a.tar.gz") == .archive && FileKind.of("README") == .other)
        #expect(FileKind.video.sentence == "A video file" && FileKind.archive.sentence == "An archive file" && FileKind.model.sentence == "An AI model file")
    }
}
