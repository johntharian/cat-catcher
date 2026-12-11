import CoreGraphics

/// Scales `image` down so its long edge is at most `maxLongEdge` pixels, keeping
/// the aspect ratio and alpha. Returns the input unchanged if it already fits.
func downscaled(_ image: CGImage, maxLongEdge: Int = 2048) -> CGImage {
    let longEdge = max(image.width, image.height)
    guard longEdge > maxLongEdge else { return image }

    let scale = Double(maxLongEdge) / Double(longEdge)
    let width = max(1, Int((Double(image.width) * scale).rounded()))
    let height = max(1, Int((Double(image.height) * scale).rounded()))

    let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        ?? CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return image }

    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage() ?? image
}
