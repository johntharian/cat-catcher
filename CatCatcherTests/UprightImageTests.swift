import CoreGraphics
import Testing
import UIKit
@testable import CatCatcher

@MainActor
@Suite struct UprightImageTests {
    /// A landscape 300×200 bitmap whose left half is red and right half is blue.
    private func landscapeBitmap(width: Int = 300, height: Int = 200) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return context.makeImage()!
    }

    /// RGBA of the pixel at (x, y) from the top-left.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &buffer, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return buffer
    }

    @Test func rightOrientedImageIsRotatedUpright() throws {
        // Camera portrait shots arrive as landscape pixels tagged `.right` (rotate 90° clockwise).
        let image = UIImage(cgImage: landscapeBitmap(), scale: 1, orientation: .right)

        let upright = try #require(uprightImage(from: image))

        #expect(upright.width == 200)
        #expect(upright.height == 300)
        // Rotated clockwise, the bitmap's left (red) half ends up on top.
        let top = pixel(upright, x: 100, y: 20)
        let bottom = pixel(upright, x: 100, y: 280)
        #expect(top[0] > 200 && top[2] < 50, "top should be red: \(top)")
        #expect(bottom[2] > 200 && bottom[0] < 50, "bottom should be blue: \(bottom)")
    }

    @Test func upImageKeepsItsSize() throws {
        let image = UIImage(cgImage: landscapeBitmap(), scale: 1, orientation: .up)
        let upright = try #require(uprightImage(from: image))
        #expect(upright.width == 300)
        #expect(upright.height == 200)
    }

    @Test func largeImageIsDownscaledInTheSamePass() throws {
        let image = UIImage(cgImage: landscapeBitmap(width: 4032, height: 3024), scale: 1, orientation: .right)

        let upright = try #require(uprightImage(from: image))

        #expect(upright.height == 2048)
        #expect(upright.width == 1536)
    }
}
