import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// The default sticker outline width for `image`: 3% of its long edge, at least 8 px.
func stickerOutlineWidth(for image: CGImage) -> CGFloat {
    max(8, (CGFloat(max(image.width, image.height)) * 0.03).rounded())
}

/// Adds a white sticker border that follows the alpha shape of `subject`.
///
/// The alpha is dilated by `width` (`CIMorphologyMaximum`), filled white, and the
/// subject is composited on top. The canvas grows by `width` on each side so the
/// border isn't clipped. The result is sRGB with alpha.
func addingStickerOutline(to subject: CGImage, width: CGFloat) -> CGImage {
    let pad = max(0, width.rounded(.up))
    let input = CIImage(cgImage: subject)
    let canvas = input.extent.insetBy(dx: -pad, dy: -pad)

    // White everywhere the subject has alpha (RGB = 1, A = subject alpha).
    let whiteSilhouette = CIFilter.colorMatrix()
    whiteSilhouette.inputImage = input
    whiteSilhouette.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
    whiteSilhouette.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
    whiteSilhouette.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
    whiteSilhouette.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
    whiteSilhouette.biasVector = CIVector(x: 1, y: 1, z: 1, w: 0)

    // Dilate the silhouette by `width`, on a clear padded canvas so it can grow outward.
    let dilate = CIFilter.morphologyMaximum()
    dilate.inputImage = whiteSilhouette.outputImage?
        .composited(over: CIImage(color: .clear).cropped(to: canvas))
    dilate.radius = Float(width)

    // A light blur softens the stair-stepped edge of the dilation.
    let border = (dilate.outputImage ?? CIImage.empty())
        .clampedToExtent()
        .applyingGaussianBlur(sigma: 0.75)
        .cropped(to: canvas)

    let sticker = input.composited(over: border)
    let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    return context.createCGImage(
        sticker, from: canvas, format: .RGBA8,
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
    ) ?? subject
}
