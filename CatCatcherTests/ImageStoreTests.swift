import CoreGraphics
import Foundation
import Testing
@testable import CatCatcher

private func makeImage(width: Int, height: Int, transparentPixelAt point: (x: Int, y: Int)? = nil) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let point {
        context.clear(CGRect(x: point.x, y: point.y, width: 1, height: 1))
    }
    return context.makeImage()!
}

/// Alpha of the pixel at (x, y) measured from the top-left corner.
private func alpha(of image: CGImage, x: Int, y: Int) -> UInt8 {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return pixel[3]
}

@Suite struct ImageStoreTests {
    let directory: URL
    let store: ImageStore

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageStoreTests-\(UUID().uuidString)", isDirectory: true)
        store = ImageStore(directory: directory)
    }

    @Test func downscaleLimitsLongEdge() {
        let result = downscaled(makeImage(width: 8064, height: 6048))
        #expect(max(result.width, result.height) == 2048)
        let aspect = Double(result.width) / Double(result.height)
        #expect(abs(aspect - 8064.0 / 6048.0) < 0.01)
    }

    @Test func downscaleLeavesSmallImages() {
        let result = downscaled(makeImage(width: 1000, height: 800))
        #expect(result.width == 1000)
        #expect(result.height == 800)
    }

    @Test func stickerRoundTripKeepsAlpha() throws {
        // CG origin is bottom-left; clearing (2, 3) there is (2, 6) from the top in a 10x10 image.
        let image = makeImage(width: 10, height: 10, transparentPixelAt: (x: 2, y: 3))
        let filename = try store.saveSticker(image)
        #expect(filename.hasSuffix(".png"))
        let loaded = try #require(store.loadImage(named: filename))
        #expect(alpha(of: loaded, x: 2, y: 6) == 0)
        #expect(alpha(of: loaded, x: 5, y: 5) == 255)
    }

    @Test func photoRoundTripIsDownscaledJPEG() throws {
        let filename = try store.savePhoto(makeImage(width: 4000, height: 3000))
        #expect(filename.hasSuffix(".jpg"))
        let loaded = try #require(store.loadImage(named: filename))
        #expect(loaded.width == 2048)
        #expect(loaded.height == 1536)
    }

    @Test func deleteRemovesFile() throws {
        let filename = try store.saveSticker(makeImage(width: 4, height: 4))
        store.delete(named: filename)
        #expect(store.loadImage(named: filename) == nil)
    }

    @Test func deleteMissingFileIsSilent() {
        store.delete(named: "nope.png")
    }
}
