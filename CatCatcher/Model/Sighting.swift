import CoreLocation
import Foundation
import SwiftData

@Model
final class Sighting {
    @Attribute(.unique) var id: UUID
    var cat: Cat?
    var capturedAt: Date
    var latitude: Double?
    var longitude: Double?
    var placeName: String?
    var photoFilename: String
    var stickerFilename: String
    var isCutout: Bool

    init(
        id: UUID = UUID(),
        cat: Cat? = nil,
        capturedAt: Date = .now,
        latitude: Double? = nil,
        longitude: Double? = nil,
        placeName: String? = nil,
        photoFilename: String,
        stickerFilename: String,
        isCutout: Bool
    ) {
        self.id = id
        self.cat = cat
        self.capturedAt = capturedAt
        self.latitude = latitude
        self.longitude = longitude
        self.placeName = placeName
        self.photoFilename = photoFilename
        self.stickerFilename = stickerFilename
        self.isCutout = isCutout
    }

    /// Where the sighting happened, or nil when location wasn't available.
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
