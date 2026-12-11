import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CatCatcher

@Suite struct StickerTransferableTests {
    @Test func transferableExportsPNGWithAlpha() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StickerTransferableTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ImageStore(directory: directory)

        // An opaque square with a transparent corner, like a sticker cutout.
        let context = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        context.clear(CGRect(x: 0, y: 0, width: 2, height: 2))
        let filename = try store.saveSticker(context.makeImage()!)

        let item = StickerTransferable(filename: filename, images: store)
        // Go through the Transferable export where the OS offers it (iOS 18.2+).
        let data: Data
        if #available(iOS 18.2, *) {
            data = try await item.exported(as: .png)
        } else {
            data = try item.pngData()
        }

        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo))
    }
}
