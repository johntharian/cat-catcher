import CoreGraphics

enum StickerResult {
    case cutout(CGImage)
    case noSubject
}

/// Turns a photo into a sticker: lifts the subject and gives it a white outline.
///
/// Input photos are assumed to be orientation-normalized (pixels upright); the
/// capture flow applies the camera's EXIF orientation first.
struct StickerMaker: Sendable {
    private let masker: any SubjectMasking

    init(masker: any SubjectMasking = VisionSubjectMasker()) {
        self.masker = masker
    }

    /// Downscales `photo` to a long edge of at most 2048 px, lifts the subject and
    /// outlines it. Nonisolated and async, so it runs off the main actor.
    func makeSticker(from photo: CGImage) async throws -> StickerResult {
        let input = downscaled(photo)
        guard let subject = try await masker.maskedSubject(from: input) else {
            return .noSubject
        }
        return .cutout(addingStickerOutline(to: subject, width: stickerOutlineWidth(for: subject)))
    }
}

/// The "Use whole photo" sticker: the downscaled photo with rounded corners (radius 6%
/// of the short edge) and the same white outline as a cutout.
/// `photo` is assumed to be orientation-normalized.
func wholePhotoSticker(from photo: CGImage) -> CGImage {
    let image = downscaled(photo)
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let radius = CGFloat(min(image.width, image.height)) * 0.06

    guard let context = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return addingStickerOutline(to: image, width: stickerOutlineWidth(for: image)) }

    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    context.interpolationQuality = .high
    context.draw(image, in: rect)
    let rounded = context.makeImage() ?? image
    return addingStickerOutline(to: rounded, width: stickerOutlineWidth(for: rounded))
}
