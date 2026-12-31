import AppKit
import Photos

/// The pictures in the Photos app. Only used after the person asked LowTide to look there and macOS agreed.
nonisolated struct PhotosApp: PictureShelf {
    static var isAllowed: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }
    /// True when the person said no before, so only System Settings can change it.
    static var isRefused: Bool { [.denied, .restricted].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    static func ask() async -> Bool { await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized }

    func pictures(isCancelled: @escaping @Sendable () -> Bool) -> [Picture] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var found: [Picture] = []
        for index in 0..<assets.count {
            if index % 1000 == 0 && isCancelled() { break }
            let asset = assets.object(at: index)
            // Screenshots have a date but aren't shots of the same moment.
            guard let taken = asset.creationDate, !asset.mediaSubtypes.contains(.photoScreenshot) else { continue }
            found.append(Picture(id: asset.localIdentifier, taken: taken, isFavourite: asset.isFavorite))
        }
        return found
    }

    func image(of id: String, size: Int) -> CGImage? {
        guard let asset = asset(id) else { return nil }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        // Pictures that are only in iCloud stay there.
        options.isNetworkAccessAllowed = false
        nonisolated(unsafe) var image: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size, height: size), contentMode: .aspectFit, options: options) { picture, _ in
            image = picture?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return image
    }

    func bytes(of id: String) -> Int64 {
        guard let asset = asset(id) else { return 0 }
        // Photos has no official way to ask for a size, so this first checks that the answer is there.
        return PHAssetResource.assetResources(for: asset).reduce(0) { sum, part in
            guard part.responds(to: NSSelectorFromString("fileSize")) else { return sum }
            return sum + ((part.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Moves pictures to Recently Deleted. macOS asks the person to confirm it first.
    static func remove(_ ids: [String]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
        }
    }

    private func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }
}
