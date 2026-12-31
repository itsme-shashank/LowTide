import CoreGraphics
import Foundation
import ImageIO
import Vision

/// One picture in a set of similar ones.
nonisolated struct Shot: Identifiable, Sendable, Equatable {
    /// A path, or the ID of a picture in the Photos app.
    let id: String
    let bytes: Int64
    /// Kept when the set is cleaned. At least one always is.
    var isKept: Bool
    /// The file. Nil for pictures in the Photos app.
    var target: Target?
}

nonisolated struct Picture: Sendable, Equatable {
    let id: String
    /// When the camera took it.
    let taken: Date
    var isFavourite = false
}

/// Somewhere pictures are kept.
nonisolated protocol PictureShelf: Sendable {
    func pictures(isCancelled: @escaping @Sendable () -> Bool) -> [Picture]
    func image(of id: String, size: Int) -> CGImage?
    func bytes(of id: String) -> Int64
}

/// Finds shots that look nearly the same, such as bursts. Everything happens on this Mac.
nonisolated enum SimilarPhotos {
    /// Shots further apart than this aren't compared.
    static let secondsApart = 30.0
    /// How different two pictures may look. In tests, moving the camera a little and some blur gave up to 0.4,
    /// and another subject 0.7 or more.
    static let mostDifferent: Float = 0.42
    /// Pictures are compared this small, because in larger ones a little blur already looks like another picture.
    private static let comparedSize = 96

    static func group(places: Places) -> JunkGroup {
        JunkGroup(
            id: "photos", name: "Similar photos", symbol: "photo.stack", hue: .rose,
            what: "Shots that look nearly the same, like bursts. LowTide keeps the sharpest one, and you can choose another.",
            after: "Photos from the Photos app go to Recently Deleted for 30 days. Picture files go to the Trash.",
            safety: .canPutBack, places: MapBuilder.personalPlaces(places)
        )
    }

    static func find(_ mac: Mac, protected: [String] = [], photosApp: (any PictureShelf)? = nil, isCancelled: @escaping @Sendable () -> Bool = { false }) -> JunkGroup? {
        var group = group(places: mac.places), small: [JunkItem] = []
        let folders = PictureFolders(mac, approved: group.places, protected: protected)
        for shelf in [folders, photosApp].compactMap({ $0 }) {
            for set in sets(on: shelf, isCancelled: isCancelled) {
                let item = item(for: set, isFile: shelf is PictureFolders, mac)
                if group.items.count < 80 { group.items.append(item) } else { small.append(item) }
            }
            if isCancelled() { return nil }
        }
        group.items = group.items.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        // The rest in one line, with the sharpest shot of every set kept.
        let targets = small.flatMap(\.removal.targets)
        if let rest = mac.item("photos/rest", count(small.count, "more set"), "The sharpest shot of each set stays", targets) { group.items.append(rest) }
        return group
    }

    private static func item(for set: [(picture: Picture, bytes: Int64, isKept: Bool)], isFile: Bool, _ mac: Mac) -> JunkItem {
        let shots = set.map { Shot(id: $0.picture.id, bytes: $0.bytes, isKept: $0.isKept, target: isFile ? Target($0.picture.id, bytes: $0.bytes, in: mac.places) : nil) }
        let folder = isFile ? mac.places.short(set[0].picture.id.parentPath).lastPathName : "the Photos app"
        var item = JunkItem(
            id: "photos/\(set.map(\.picture.id).min() ?? "")", name: set[0].picture.taken.formatted(date: .long, time: .shortened),
            note: "\(shots.count) similar shots in \(folder)", bytes: 0, removal: isFile ? .trash([]) : .photos([]), shots: shots
        )
        item.countShots()
        return item
    }

    // MARK: Comparing

    static func sets(on shelf: any PictureShelf, isCancelled: @escaping @Sendable () -> Bool) -> [[(picture: Picture, bytes: Int64, isKept: Bool)]] {
        let pictures = shelf.pictures(isCancelled: isCancelled).sorted { ($0.taken, $0.id) < ($1.taken, $1.id) }
        // Only shots from the same half minute can be a burst, so nothing else has to be opened.
        var runs: [[Picture]] = []
        for picture in pictures {
            if let last = runs.last?.last, picture.taken.timeIntervalSince(last.taken) <= secondsApart { runs[runs.count - 1].append(picture) } else { runs.append([picture]) }
        }
        runs.removeAll { $0.count < 2 }

        let lock = NSLock()
        nonisolated(unsafe) var found: [Int: [[(Picture, Double)]]] = [:]
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .utility
        for (index, run) in runs.enumerated() {
            queue.addOperation {
                var sets: [(first: VNFeaturePrintObservation, shots: [(Picture, Double)])] = []
                for picture in run {
                    if isCancelled() { return }
                    autoreleasepool {
                        guard let image = shelf.image(of: picture.id, size: 480), let look = look(of: image) else { return }
                        let shot = (picture, sharpness(of: image))
                        // Compared with the first of a set, so a slow pan doesn't end up as one long set.
                        if let match = sets.firstIndex(where: { distance($0.first, look) <= mostDifferent }) { sets[match].shots.append(shot) } else { sets.append((look, [shot])) }
                    }
                }
                let alike = sets.map(\.shots).filter { $0.count > 1 }
                if !alike.isEmpty { lock.withLock { found[index] = alike } }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return found.sorted { $0.key < $1.key }.flatMap(\.value).map { set in
            let best = set.max { ($0.0.isFavourite ? 1 : 0, $0.1) < ($1.0.isFavourite ? 1 : 0, $1.1) }?.0.id
            return set.map { ($0.0, shelf.bytes(of: $0.0.id), $0.0.id == best || $0.0.isFavourite) }
        }
    }

    private static func look(of image: CGImage) -> VNFeaturePrintObservation? {
        let scale = Double(comparedSize) / Double(max(image.width, image.height, 1)), width = max(8, Int(Double(image.width) * scale)), height = max(8, Int(Double(image.height) * scale))
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = canvas.makeImage() else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.first
    }

    private static func distance(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) -> Float {
        var distance: Float = .infinity
        try? a.computeDistance(&distance, to: b)
        return distance
    }

    /// How strongly neighbouring pixels differ. A blurry shot scores lower than a crisp one of the same scene.
    static func sharpness(of image: CGImage) -> Double {
        let width = min(256, image.width), height = max(1, image.height * width / max(1, image.width))
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard width > 2, height > 2, let canvas = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        canvas.interpolationQuality = .medium
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var sum = 0.0, squares = 0.0, count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let edge = Double(4 * Int(pixels[i]) - Int(pixels[i - 1]) - Int(pixels[i + 1]) - Int(pixels[i - width]) - Int(pixels[i + width]))
                sum += edge
                squares += edge * edge
                count += 1
            }
        }
        return squares / count - (sum / count) * (sum / count)
    }
}

/// Picture files in someone's own folders.
nonisolated struct PictureFolders: PictureShelf {
    private let places: Places
    private let files: [String: Int64]

    init(_ mac: Mac, approved: [String], protected: [String]) {
        places = mac.places
        let guardian = SafetyGuard(places: mac.places, protected: protected)
        var names: [String: [String: Int]] = [:], files: [String: Int64] = [:]
        for file in mac.personalFiles() where ["jpg", "jpeg", "heic", "heif"].contains(file.path.fileExtension) {
            let folder = file.path.parentPath, name = (file.path.lastPathName as NSString).deletingPathExtension.lowercased()
            if names[folder] == nil {
                names[folder] = Dictionary(FileManager.default.names(in: mac.places.real(folder)).map { (($0 as NSString).deletingPathExtension.lowercased(), 1) }, uniquingKeysWith: +)
            }
            // A picture with a raw file, a live video or an edit next to it belongs with them, so it stays.
            guard names[folder]?[name] == 1, (try? guardian.checkPlace(file.path, approved: approved)) != nil else { continue }
            files[file.path] = file.entry.bytes
        }
        self.files = files
    }

    func pictures(isCancelled: @escaping @Sendable () -> Bool) -> [Picture] {
        let paths = files.keys.sorted(), lock = NSLock()
        nonisolated(unsafe) var found: [Picture] = []
        DispatchQueue.concurrentPerform(iterations: (paths.count + 63) / 64) { part in
            if isCancelled() { return }
            let some = paths[(part * 64)..<min(paths.count, part * 64 + 64)].compactMap { path in autoreleasepool { taken(path).map { Picture(id: path, taken: $0) } } }
            lock.withLock { found += some }
        }
        return found
    }

    /// The date the camera wrote into the picture. Screenshots and downloads don't have one, and aren't bursts.
    private func taken(_ path: String) -> Date? {
        guard let source = CGImageSourceCreateWithURL(places.url(path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let exif = facts[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard numbers.count == 6, numbers[0] > 1980 else { return nil }
        let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4], second: numbers[5]))
        return date?.addingTimeInterval(Double("0." + (exif[kCGImagePropertyExifSubsecTimeOriginal] as? String ?? "0")) ?? 0)
    }

    func image(of id: String, size: Int) -> CGImage? { Self.image(places.url(id), size: size) }

    static func image(_ file: URL, size: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary)
    }

    func bytes(of id: String) -> Int64 { files[id] ?? 0 }
}

nonisolated extension JunkItem {
    /// Keeps a shot or gives it up. The last one that's kept always stays.
    mutating func keep(_ id: Shot.ID, _ isKept: Bool) {
        guard let index = shots.firstIndex(where: { $0.id == id }), isKept || shots.filter(\.isKept).count > 1 || !shots[index].isKept else { return }
        shots[index].isKept = isKept
        countShots()
    }

    /// Keeps only this one.
    mutating func keepOnly(_ id: Shot.ID) {
        guard shots.contains(where: { $0.id == id }) else { return }
        for index in shots.indices { shots[index].isKept = shots[index].id == id }
        countShots()
    }

    mutating func countShots() {
        let leaving = shots.filter { !$0.isKept }
        bytes = leaving.reduce(0) { $0 + $1.bytes }
        if case .photos = removal { removal = .photos(leaving.map(\.id)) } else { removal = .trash(leaving.compactMap(\.target)) }
        if bytes == 0 { isOn = false }
    }
}

nonisolated extension Mac {
    /// Files of 1 MB or more in the folders people use themselves. Code projects, hidden folders and anything
    /// Finder shows as one item are left out. A project can need the same file in two places.
    func personalFiles() -> [(path: String, entry: FileEntry)] {
        guard let home = folder("~") else { return [] }
        let skipped: Set<String> = ["node_modules", "Pods", "target", "build", "DerivedData"]
        var found: [(String, FileEntry)] = []
        tree.walk(home) { index in
            let name = tree.name(index)
            if index != home {
                if name.hasPrefix(".") || skipped.contains(name) || places.isPackage(name) { return false }
                if tree.parent(index) == home && ["Library", "Applications"].contains(name) { return false }
                if access(places.real(tree.path(index)) + "/.git", F_OK) == 0 { return false }
            }
            for file in tree.files(in: index) { found.append((tree.path(file), file)) }
            return true
        }
        return found
    }
}
