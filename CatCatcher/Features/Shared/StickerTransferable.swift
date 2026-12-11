import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum StickerExportError: Error {
    case missingImage
    case encodingFailed
}

/// A stored sticker exported as a transparent PNG, for `ShareLink` and "Copy sticker".
struct StickerTransferable: Transferable {
    let filename: String
    var images: any ImageStoring = ImageStore.shared

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try $0.pngData() }
    }

    /// The sticker encoded as PNG, keeping its alpha channel.
    func pngData() throws -> Data {
        guard let image = images.loadImage(named: filename) else { throw StickerExportError.missingImage }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else { throw StickerExportError.encodingFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw StickerExportError.encodingFailed }
        return data as Data
    }
}
