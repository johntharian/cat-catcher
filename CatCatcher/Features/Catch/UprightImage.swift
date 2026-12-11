import CoreGraphics
import UIKit

/// Redraws a camera `UIImage` so its pixels are upright (applying `imageOrientation`),
/// downscaling in the same pass so the long edge is at most `maxLongEdge` pixels.
/// Doing both at once avoids a full-resolution (48 MP) intermediate bitmap.
func uprightImage(from image: UIImage, maxLongEdge: CGFloat = 2048) -> CGImage? {
    // `size` is in points and already accounts for the orientation.
    let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    let longEdge = max(pixelSize.width, pixelSize.height)
    guard longEdge > 0 else { return nil }
    let factor = min(1, maxLongEdge / longEdge)
    let target = CGSize(
        width: max(1, (pixelSize.width * factor).rounded()),
        height: max(1, (pixelSize.height * factor).rounded())
    )

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    format.preferredRange = .standard
    let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
        image.draw(in: CGRect(origin: .zero, size: target))
    }
    return rendered.cgImage
}
