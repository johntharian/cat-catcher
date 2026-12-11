import CoreGraphics
import Foundation
import SwiftUI

/// Shows a stored image (sticker or photo), loaded off the main thread and cached.
struct StickerImageView: View {
    let filename: String
    var images: any ImageStoring = ImageStore.shared

    @State private var image: CGImage?

    init(filename: String, images: any ImageStoring = ImageStore.shared) {
        self.filename = filename
        self.images = images
        _image = State(initialValue: StickerImageCache.shared.cached(filename))
    }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "cat.fill")
                    .font(.title)
                    .foregroundStyle(.orange.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: filename) {
            image = await StickerImageCache.shared.image(named: filename, images: images)
        }
    }
}

/// Decoded images by filename. Filenames are unique UUIDs, so entries never go stale.
final class StickerImageCache: @unchecked Sendable {
    static let shared = StickerImageCache()

    // NSCache is thread-safe.
    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 150
        return cache
    }()

    func cached(_ filename: String) -> CGImage? {
        cache.object(forKey: filename as NSString)
    }

    func image(named filename: String, images: any ImageStoring) async -> CGImage? {
        if let hit = cached(filename) { return hit }
        let loaded = await Task.detached(priority: .userInitiated) {
            images.loadImage(named: filename)
        }.value
        if let loaded {
            cache.setObject(loaded, forKey: filename as NSString)
        }
        return loaded
    }

    /// A small decoded thumbnail (long edge ≤ `maxPixelSize`), loaded off the main thread and cached.
    func thumbnail(named filename: String, maxPixelSize: Int, images: any ImageStoring) async -> CGImage? {
        let key = thumbnailKey(filename, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) { return hit }
        let loaded = await Task.detached(priority: .userInitiated) {
            images.loadThumbnail(named: filename, maxPixelSize: maxPixelSize)
        }.value
        if let loaded {
            cache.setObject(loaded, forKey: key)
        }
        return loaded
    }

    func cachedThumbnail(_ filename: String, maxPixelSize: Int) -> CGImage? {
        cache.object(forKey: thumbnailKey(filename, maxPixelSize: maxPixelSize))
    }

    private func thumbnailKey(_ filename: String, maxPixelSize: Int) -> NSString {
        "\(filename)#thumb\(maxPixelSize)" as NSString
    }
}
