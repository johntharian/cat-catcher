import CoreGraphics
import Foundation
import Testing
@testable import CatCatcher

// MARK: - Fakes and helpers

/// Records the size of every image handed to the masker.
private actor SizeRecorder {
    private(set) var sizes: [(width: Int, height: Int)] = []
    func record(_ image: CGImage) { sizes.append((image.width, image.height)) }
}

private struct FakeMasker: SubjectMasking {
    let subject: CGImage?
    var recorder: SizeRecorder?

    func maskedSubject(from image: CGImage) async throws -> CGImage? {
        await recorder?.record(image)
        return subject
    }
}

private func makeContext(width: Int, height: Int) -> CGContext {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
}

private func opaqueImage(width: Int, height: Int) -> CGImage {
    let context = makeContext(width: width, height: height)
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// A 100×100 opaque red circle centered on a 200×200 transparent canvas.
private func circleOnTransparentCanvas() -> CGImage {
    let context = makeContext(width: 200, height: 200)
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fillEllipse(in: CGRect(x: 50, y: 50, width: 100, height: 100))
    return context.makeImage()!
}

private struct RGBA: Equatable {
    let r, g, b, a: UInt8
    var isOpaqueWhite: Bool { a == 255 && r >= 250 && g >= 250 && b >= 250 }
}

/// Decoded sRGB pixels of an image, addressed from the top-left corner.
private struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = buffer
    }

    subscript(x: Int, y: Int) -> RGBA {
        let i = (y * width + x) * 4
        return RGBA(r: bytes[i], g: bytes[i + 1], b: bytes[i + 2], a: bytes[i + 3])
    }
}

// MARK: - Tests

@Suite struct StickerMakerTests {
    @Test func noSubjectMapsToNoSubject() async throws {
        let maker = StickerMaker(masker: FakeMasker(subject: nil))
        let result = try await maker.makeSticker(from: opaqueImage(width: 64, height: 48))
        guard case .noSubject = result else {
            Issue.record("Expected .noSubject, got \(result)")
            return
        }
    }

    @Test func subjectMapsToOutlinedCutout() async throws {
        let subject = circleOnTransparentCanvas()
        let maker = StickerMaker(masker: FakeMasker(subject: subject))
        let result = try await maker.makeSticker(from: opaqueImage(width: 64, height: 48))
        guard case .cutout(let sticker) = result else {
            Issue.record("Expected .cutout, got \(result)")
            return
        }
        // 3% of 200 is 6, so the 8 px minimum applies.
        #expect(sticker.width == 200 + 16)
        #expect(sticker.height == 200 + 16)
    }

    @Test func outlineWidthIsThreePercentOfLongEdgeWithEightPixelMinimum() {
        #expect(stickerOutlineWidth(for: opaqueImage(width: 1000, height: 400)) == 30)
        #expect(stickerOutlineWidth(for: opaqueImage(width: 100, height: 200)) == 8)
    }

    @Test func outlineAddsOpaqueWhiteRing() {
        let width: CGFloat = 10
        let result = addingStickerOutline(to: circleOnTransparentCanvas(), width: width)

        #expect(result.width == 200 + 20)
        #expect(result.height == 200 + 20)

        let pixels = Pixels(result)
        // Circle spans x 60...160 on the padded canvas; its row of symmetry is y = 110.
        #expect(pixels[55, 110].isOpaqueWhite, "just outside the left edge: \(pixels[55, 110])")
        #expect(pixels[165, 110].isOpaqueWhite, "just outside the right edge: \(pixels[165, 110])")
        #expect(pixels[110, 55].isOpaqueWhite, "just outside the top edge: \(pixels[110, 55])")
        // The subject stays on top of the outline.
        #expect(pixels[110, 110] == RGBA(r: 255, g: 0, b: 0, a: 255))
        // The ring follows the circle, so beyond `width` it is clear.
        #expect(pixels[45, 110].a == 0)
        #expect(pixels[0, 0].a == 0)
        #expect(pixels[30, 30].a == 0)
    }

    @Test func makeStickerDownscalesInput() async throws {
        let recorder = SizeRecorder()
        let maker = StickerMaker(masker: FakeMasker(subject: nil, recorder: recorder))
        _ = try await maker.makeSticker(from: opaqueImage(width: 8064, height: 6048))

        let sizes = await recorder.sizes
        #expect(sizes.count == 1)
        #expect(sizes.first.map { max($0.width, $0.height) } == 2048)
    }

    @Test func wholePhotoStickerHasTransparentCorners() {
        let photo = opaqueImage(width: 400, height: 300)
        let sticker = wholePhotoSticker(from: photo)
        let outline = Int(stickerOutlineWidth(for: photo)) // 12

        #expect(sticker.width == 400 + 2 * outline)
        #expect(sticker.height == 300 + 2 * outline)

        let pixels = Pixels(sticker)
        for (x, y) in [(0, 0), (sticker.width - 1, 0), (0, sticker.height - 1), (sticker.width - 1, sticker.height - 1)] {
            #expect(pixels[x, y].a == 0, "corner (\(x), \(y)) should be clear: \(pixels[x, y])")
        }
        // The photo's own corner is rounded away (radius 18 px), so it isn't photo-coloured.
        let photoCorner = pixels[outline, outline]
        #expect(photoCorner.b < 150 || photoCorner.isOpaqueWhite, "photo corner should be rounded: \(photoCorner)")
        // White border along the straight edges, photo in the middle.
        #expect(pixels[sticker.width / 2, outline / 2].isOpaqueWhite)
        #expect(pixels[sticker.width / 2, sticker.height / 2].a == 255)
        #expect(!pixels[sticker.width / 2, sticker.height / 2].isOpaqueWhite)
    }
}
