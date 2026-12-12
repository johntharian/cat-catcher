import CoreLocation
import Foundation

/// One sighting on the map, drawn as that sighting's own sticker.
struct MapPin: Identifiable, Equatable {
    /// The sighting's id.
    let id: UUID
    let catID: UUID
    let coordinate: CLLocationCoordinate2D
    let stickerFilename: String
    /// When the sighting was caught; groups on the map show their newest cats.
    let capturedAt: Date

    static func == (lhs: MapPin, rhs: MapPin) -> Bool {
        lhs.id == rhs.id
            && lhs.catID == rhs.catID
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.stickerFilename == rhs.stickerFilename
            && lhs.capturedAt == rhs.capturedAt
    }
}

/// Pins for every located sighting (optionally only one cat's), skipping
/// sightings without coordinates or without a cat.
func mapPins(from sightings: [Sighting], onlyCat: UUID?) -> [MapPin] {
    sightings.compactMap { sighting in
        guard !sighting.isDeleted,
              let coordinate = sighting.coordinate,
              let catID = sighting.cat?.id,
              onlyCat == nil || catID == onlyCat
        else { return nil }
        return MapPin(
            id: sighting.id, catID: catID, coordinate: coordinate,
            stickerFilename: sighting.stickerFilename, capturedAt: sighting.capturedAt
        )
    }
}
