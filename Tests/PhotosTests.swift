import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// Takes made-up photos of the account pictures that come with macOS, so the tests don't need anyone's own.
nonisolated enum FakeCamera {
    enum Scene: String { case owl = "Animals/Owl", guitar = "Instruments/Guitar", leaf = "Nature/Leaf" }

    /// `shift` moves the camera a little, from 0 to 0.08.
    static func shoot(_ scene: Scene, shift: Double = 0, blur: Double = 0) throws -> CGImage {
        let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: "/Library/User Pictures/\(scene.rawValue).heic") as CFURL, nil)
        let whole = try #require(source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 960] as CFDictionary) })
        var picture = CIImage(cgImage: whole)
        let size = picture.extent
        if blur > 0 { picture = picture.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur * size.width / 480]).cropped(to: size) }
        picture = picture.cropped(to: CGRect(x: size.width * shift, y: size.height * shift / 2, width: size.width * 0.92, height: size.height * 0.92))
        return try #require(CIContext().createCGImage(picture, from: picture.extent))
    }
}

nonisolated extension FakeMac {
    func photo(_ path: String, _ image: CGImage, taken: String?) throws {
        try make(places.expand(path).parentPath)
        let data = NSMutableData(), type = path.hasSuffix(".heic") ? UTType.heic : .jpeg
        let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        let facts: [CFString: Any] = taken.map { [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: $0]] } ?? [:]
        CGImageDestinationAddImage(file, image, facts.merging([kCGImageDestinationLossyCompressionQuality: 1]) { $1 } as CFDictionary)
        #expect(CGImageDestinationFinalize(file))
        // Blurry pictures pack smaller, so all of them are made at least 1.2 MB.
        if data.length < 1_200_000 { data.append(Data(count: 1_200_000 - data.length)) }
        try data.write(to: places.url(path))
    }
}

struct SimilarPhotosTests {
    @Test func findsBurstsAndKeepsTheSharpest() throws {
        let mac = try FakeMac()
        let soft = try FakeCamera.shoot(.owl, blur: 1.5), crisp = try FakeCamera.shoot(.owl, shift: 0.03), third = try FakeCamera.shoot(.owl, shift: 0.05, blur: 1)
        try mac.photo("~/Pictures/Trip/IMG_1.jpg", soft, taken: "2026:03:14 14:20:05")
        try mac.photo("~/Pictures/Trip/IMG_2.jpg", crisp, taken: "2026:03:14 14:20:07")
        try mac.photo("~/Pictures/Trip/IMG_3.jpg", third, taken: "2026:03:14 14:20:09")
        // Another subject at the same moment, and the same subject an hour later.
        try mac.photo("~/Pictures/Trip/IMG_4.jpg", FakeCamera.shoot(.guitar), taken: "2026:03:14 14:20:11")
        try mac.photo("~/Pictures/Trip/IMG_5.jpg", crisp, taken: "2026:03:14 15:20:07")
        // A download without a camera date.
        try mac.photo("~/Pictures/Trip/poster.jpg", crisp, taken: nil)
        // A picture that belongs with a raw file.
        try mac.photo("~/Pictures/Trip/IMG_6.jpg", crisp, taken: "2026:03:14 14:20:12")
        try mac.file("~/Pictures/Trip/IMG_6.dng", kb: 1500)

        let group = try #require(SimilarPhotos.find(mac.look())), item = try #require(group.items.first)
        #expect(group.items.count == 1 && item.shots.count == 3 && !item.isOn)
        #expect(item.note == "3 similar shots in Trip")
        #expect(item.shots.filter(\.isKept).map(\.id.lastPathName) == ["IMG_2.jpg"])
        #expect(Set(item.removal.targets.map(\.path.lastPathName)) == ["IMG_1.jpg", "IMG_3.jpg"])
        #expect(item.bytes == item.removal.targets.reduce(0) { $0 + $1.bytes } && item.bytes > 2_000_000)
        expectAllowed(group, mac)
        #expect(SimilarPhotos.find(mac.look(), protected: ["~/Pictures/Trip"])?.items.isEmpty == true)
        #expect(SimilarPhotos.find(mac.look(), isCancelled: { true }) == nil)
    }

    @Test func alwaysKeepsOne() throws {
        let shots = ["a", "b", "c"].map { Shot(id: $0, bytes: 10, isKept: $0 == "a") }
        var item = JunkItem(id: "x", name: "", note: "", bytes: 20, isOn: true, removal: .photos(["b", "c"]), shots: shots)
        item.keep("a", false)
        #expect(item.shots[0].isKept, "the last one stays")
        item.keep("b", true)
        item.keep("a", false)
        #expect(item.removal == .photos(["a", "c"]) && item.bytes == 20)
        item.keepOnly("c")
        #expect(item.removal == .photos(["a", "b"]) && item.shots.map(\.isKept) == [false, false, true])
        item.keep("a", true)
        item.keep("b", true)
        #expect(item.bytes == 0 && !item.isOn && item.removal == .photos([]))
    }

    /// Stands in for the Photos app.
    struct Album: PictureShelf {
        let images: [String: CGImage]
        var favourites: Set<String> = ["2"]
        func pictures(isCancelled: @escaping @Sendable () -> Bool) -> [Picture] { images.keys.sorted().enumerated().map { Picture(id: $1, taken: Date(timeIntervalSince1970: 1_800_000_000 + Double($0)), isFavourite: favourites.contains($1)) } }
        func image(of id: String, size: Int) -> CGImage? { images[id] }
        func bytes(of id: String) -> Int64 { 3_000_000 }
    }

    @Test func looksInThePhotosApp() throws {
        let mac = try FakeMac(), album = try Album(images: ["1": FakeCamera.shoot(.leaf), "2": FakeCamera.shoot(.leaf, shift: 0.02, blur: 1), "3": FakeCamera.shoot(.leaf, shift: 0.04)])
        let group = try #require(SimilarPhotos.find(mac.look(), photosApp: album))
        #expect(group.items.count == 1)
        #expect(group.items[0].removal == .photos(["1", "3"]), "a favourite stays, even when it's less sharp")
        #expect(group.items[0].note == "3 similar shots in the Photos app")
        let both = try #require(SimilarPhotos.find(mac.look(), photosApp: Album(images: album.images, favourites: ["2", "3"])))
        #expect(both.items.map(\.removal) == [.photos(["1"])], "every favourite stays")
    }
}
