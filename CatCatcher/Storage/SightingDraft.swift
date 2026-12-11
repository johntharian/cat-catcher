import CoreGraphics
import Foundation

/// A captured sighting that hasn't been saved yet: images in memory plus capture details.
struct SightingDraft {
    var photo: CGImage
    var sticker: CGImage
    var isCutout: Bool
    var capturedAt: Date
    var latitude: Double?
    var longitude: Double?
    var placeName: String?
}
