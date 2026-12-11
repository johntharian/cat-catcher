import CoreGraphics
import Foundation
import SwiftUI

/// Shows a stored image (sticker or photo), loaded off the main thread and cached.
/// Pass `maxPixelSize` (about 3× the largest point size it's shown at) to decode a small
/// thumbnail instead of the full image; omit it only where the full resolution is needed.
struct StickerImageView: View {
    let filename: String
    let maxPixelSize: Int?
    var images: any ImageStoring = ImageStore.shared

    @State private var image: CGImage?

    init(filename: String, maxPixelSize: Int? = nil, images: any ImageStoring = ImageStore.shared) {
        self.filename = filename
        self.maxPixelSize = maxPixelSize
        self.images = images
        _image = State(initialValue: StickerImageCache.shared.cached(filename, maxPixelSize: maxPixelSize))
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
            image = await StickerImageCache.shared.image(named: filename, maxPixelSize: maxPixelSize, images: images)
        }
    }
}

/// Decoded images keyed by filename and size. Filenames are unique UUIDs, so entries
/// never go stale. Bounded by decoded bytes, so a few full-size photos can't crowd out memory.
final class StickerImageCache: @unchecked Sendable {
    static let shared = StickerImageCache()

    // NSCache is thread-safe.
    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// The cached image for `filename` at `maxPixelSize` (nil: full size), if decoded already.
    func cached(_ filename: String, maxPixelSize: Int? = nil) -> CGImage? {
        cache.object(forKey: key(filename, maxPixelSize: maxPixelSize))
    }

    /// `filename` decoded off the main thread: a thumbnail with long edge ≤ `maxPixelSize`,
    /// or the full image when `maxPixelSize` is nil. Cached by filename and size.
    func image(named filename: String, maxPixelSize: Int? = nil, images: any ImageStoring) async -> CGImage? {
        let key = key(filename, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) { return hit }
        let loaded = await Task.detached(priority: .userInitiated) {
            if let maxPixelSize {
                images.loadThumbnail(named: filename, maxPixelSize: maxPixelSize)
            } else {
                images.loadImage(named: filename)
            }
        }.value
        if let loaded {
            cache.setObject(loaded, forKey: key, cost: loaded.bytesPerRow * loaded.height)
        }
        return loaded
    }

    private func key(_ filename: String, maxPixelSize: Int?) -> NSString {
        guard let maxPixelSize else { return filename as NSString }
        return "\(filename)#thumb\(maxPixelSize)" as NSString
    }
}
