import CoreGraphics
import CoreImage
import Vision

/// Lifts the foreground subject out of a photo.
protocol SubjectMasking: Sendable {
    /// Returns the subject on a transparent background, cropped to its bounds,
    /// or nil if no subject was found.
    func maskedSubject(from image: CGImage) async throws -> CGImage?
}

/// Subject lifting with Vision's foreground instance mask (iOS 17+), combining all
/// detected instances into one cutout.
///
/// `image` is assumed to be orientation-normalized (pixels upright); the capture
/// flow applies the camera's EXIF orientation before calling this.
/// Vision may fail or find nothing in the simulator; verify the real cutout on device.
struct VisionSubjectMasker: SubjectMasking {
    /// Nonisolated and async, so the Vision work runs off the main actor.
    func maskedSubject(from image: CGImage) async throws -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])

        guard let observation = request.results?.first else { return nil }
        let instances = observation.allInstances
        guard !instances.isEmpty else { return nil }

        let buffer = try observation.generateMaskedImage(
            ofInstances: instances, from: handler, croppedToInstancesExtent: true
        )
        let masked = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(
            masked, from: masked.extent, format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        )
    }
}
