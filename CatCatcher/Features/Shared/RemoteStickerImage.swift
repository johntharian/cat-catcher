import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Shows an image from the public map server (a sticker or photo), downloaded and
/// decoded off the main thread and cached by URL. A cat placeholder shows meanwhile,
/// and stays if the image can't be loaded.
struct RemoteStickerImage: View {
    let url: URL?
    /// About 3× the largest point size it's shown at.
    let maxPixelSize: Int

    @State private var image: CGImage?

    init(url: URL?, maxPixelSize: Int) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        _image = State(initialValue: url.flatMap { RemoteImageLoader.shared.cached($0, maxPixelSize: maxPixelSize) })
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
        .task(id: url) {
            guard let url else { return }
            if let loaded = await RemoteImageLoader.shared.image(at: url, maxPixelSize: maxPixelSize) {
                image = loaded
            }
        }
    }
}

/// Downloads and decodes server images, keyed by URL and size in an `NSCache`.
/// Server paths are per sighting, so an entry only goes stale if a sighting's image is
/// replaced; that is rare and fixed by the next launch.
final class RemoteImageLoader: @unchecked Sendable {
    static let shared = RemoteImageLoader()

    // NSCache is thread-safe.
    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 64 * 1024 * 1024)
        return URLSession(configuration: configuration)
    }()

    /// The decoded image for `url` at `maxPixelSize`, if loaded already.
    func cached(_ url: URL, maxPixelSize: Int) -> CGImage? {
        cache.object(forKey: key(url, maxPixelSize: maxPixelSize))
    }

    /// `url`'s image as a thumbnail with long edge ≤ `maxPixelSize`, or nil if it can't be
    /// downloaded or decoded (including when the calling task is cancelled).
    func image(at url: URL, maxPixelSize: Int) async -> CGImage? {
        let key = key(url, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) { return hit }
        guard let (data, response) = try? await session.data(from: url),
              ((response as? HTTPURLResponse)?.statusCode ?? 200) < 400
        else { return nil }
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.thumbnail(from: data, maxPixelSize: maxPixelSize)
        }.value
        if let decoded {
            cache.setObject(decoded, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        }
        return decoded
    }

    private static func thumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func key(_ url: URL, maxPixelSize: Int) -> NSString {
        "\(url.absoluteString)#\(maxPixelSize)" as NSString
    }
}
