import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Stores photo and sticker images as files, referenced by filename.
protocol ImageStoring: AnyObject, Sendable {
    /// Downscales and saves `image` as JPEG; returns the new filename.
    func savePhoto(_ image: CGImage) throws -> String
    /// Downscales and saves `image` as PNG (keeping alpha); returns the new filename.
    func saveSticker(_ image: CGImage) throws -> String
    func loadImage(named: String) -> CGImage?
    /// A decoded thumbnail whose long edge is at most `maxPixelSize`. Call off the main thread.
    func loadThumbnail(named: String, maxPixelSize: Int) -> CGImage?
    /// Removes the file; does nothing if it doesn't exist.
    func delete(named: String)
}

enum ImageStoreError: Error {
    case encodingFailed
}

final class ImageStore: ImageStoring {
    /// Images in Application Support/Images (included in device backup).
    static let shared = ImageStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("Images", isDirectory: true)
    )

    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func savePhoto(_ image: CGImage) throws -> String {
        try write(image, type: .jpeg, fileExtension: "jpg", options: [
            kCGImageDestinationLossyCompressionQuality: 0.85,
        ])
    }

    func saveSticker(_ image: CGImage) throws -> String {
        try write(image, type: .png, fileExtension: "png", options: [:])
    }

    /// The full-size image, decoded now (on the calling thread) rather than lazily when first drawn.
    func loadImage(named name: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url(for: name) as CFURL, nil) else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }

    func loadThumbnail(named name: String, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url(for: name) as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func delete(named name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
    }

    /// Where the file named `name` lives (it may not exist).
    func fileURL(named name: String) -> URL {
        url(for: name)
    }

    private func url(for name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    private func write(
        _ image: CGImage, type: UTType, fileExtension: String, options: [CFString: Any]
    ) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).\(fileExtension)"
        let url = url(for: name)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil
        ) else { throw ImageStoreError.encodingFailed }
        CGImageDestinationAddImage(destination, downscaled(image), options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw ImageStoreError.encodingFailed
        }
        return name
    }
}
