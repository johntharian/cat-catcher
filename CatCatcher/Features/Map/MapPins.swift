import CoreLocation
import Foundation

/// One sighting on the map, drawn as that sighting's own sticker.
///
/// Own sightings come from local data. Other people's public sightings (`isOthers`)
/// come from the server: their sticker is `remoteStickerURL` (`stickerFilename` is empty),
/// their coordinate is the server's blurred spot, and they carry what the chooser and the
/// read-only cat view need.
struct MapPin: Identifiable, Equatable {
    /// The sighting's id.
    let id: UUID
    let catID: UUID
    let coordinate: CLLocationCoordinate2D
    let stickerFilename: String
    /// When the sighting was caught; groups on the map show their newest cats.
    let capturedAt: Date
    /// Another person's public sighting, drawn with a white ring.
    var isOthers: Bool = false
    var remoteStickerURL: URL? = nil
    /// The cat's owner, for other people's pins.
    var ownerID: UUID? = nil
    var catName: String? = nil
    /// The owner's public display name, for other people's pins.
    var ownerName: String? = nil
    /// The rough public area ("Seen around …"), for other people's pins.
    var areaName: String? = nil

    static func == (lhs: MapPin, rhs: MapPin) -> Bool {
        lhs.id == rhs.id
            && lhs.catID == rhs.catID
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.stickerFilename == rhs.stickerFilename
            && lhs.capturedAt == rhs.capturedAt
            && lhs.isOthers == rhs.isOthers
            && lhs.remoteStickerURL == rhs.remoteStickerURL
            && lhs.ownerID == rhs.ownerID
            && lhs.catName == rhs.catName
            && lhs.ownerName == rhs.ownerName
            && lhs.areaName == rhs.areaName
    }
}

extension MapPin {
    /// A pin for another person's public sighting, at the spot the server gives.
    init(publicRow row: PublicSightingRow) {
        self.init(
            id: row.sightingID, catID: row.catID, coordinate: row.coordinate,
            stickerFilename: "", capturedAt: row.capturedAt,
            isOthers: true, remoteStickerURL: row.stickerURL, ownerID: row.ownerID,
            catName: row.catName, ownerName: row.displayName, areaName: row.areaName
        )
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
