import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares images for public upload: re-encoded from pixels only, so GPS/EXIF/other metadata is dropped.
enum UploadImages {
    private static let photoLongEdge = 1600

    static func photoJPEG(from fileURL: URL) throws -> Data {
        try encode(
            downscaled(try decode(fileURL, applyTransform: true), maxLongEdge: photoLongEdge),
            type: .jpeg, options: [kCGImageDestinationLossyCompressionQuality: 0.85]
        )
    }

    static func stickerPNG(from fileURL: URL) throws -> Data {
        try encode(try decode(fileURL, applyTransform: false), type: .png, options: [:])
    }

    /// Decodes pixels only. The photo is rotated upright first, since the orientation tag is dropped on re-encode.
    private static func decode(_ url: URL, applyTransform: Bool) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ImageStoreError.encodingFailed
        }
        let image: CGImage?
        if applyTransform {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 100_000,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image else { throw ImageStoreError.encodingFailed }
        return image
    }

    private static func encode(_ image: CGImage, type: UTType, options: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw ImageStoreError.encodingFailed }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageStoreError.encodingFailed }
        return try withoutEncoderMetadata(data as Data, type: type)
    }

    /// The encoder adds a bare Exif block (colour space, pixel size). Copy the compressed image
    /// without it, so the upload carries no metadata dictionaries at all.
    private static func withoutEncoderMetadata(_ encoded: Data, type: UTType) throws -> Data {
        guard let source = CGImageSourceCreateWithData(encoded as CFData, nil) else {
            throw ImageStoreError.encodingFailed
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { throw ImageStoreError.encodingFailed }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
            kCGImageDestinationMergeMetadata: false,
        ]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error)
        else { throw ImageStoreError.encodingFailed }
        return output as Data
    }
}
