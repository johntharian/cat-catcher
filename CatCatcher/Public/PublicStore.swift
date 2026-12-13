import CoreLocation
import Foundation
import MapKit

/// A map rectangle in degrees. `minLongitude > maxLongitude` means it crosses the antimeridian.
struct GeoRect: Equatable, Sendable {
    var minLatitude: Double
    var minLongitude: Double
    var maxLatitude: Double
    var maxLongitude: Double

    init(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        self.minLatitude = minLatitude
        self.minLongitude = minLongitude
        self.maxLatitude = maxLatitude
        self.maxLongitude = maxLongitude
    }

    /// The region's bounds, with longitudes wrapped into [-180, 180].
    init(region: MKCoordinateRegion) {
        let halfLat = region.span.latitudeDelta / 2
        let halfLon = min(region.span.longitudeDelta, 360) / 2
        minLatitude = max(region.center.latitude - halfLat, -90)
        maxLatitude = min(region.center.latitude + halfLat, 90)
        if halfLon >= 180 {
            minLongitude = -180
            maxLongitude = 180
        } else {
            minLongitude = GeoRect.wrapped(region.center.longitude - halfLon)
            maxLongitude = GeoRect.wrapped(region.center.longitude + halfLon)
        }
    }

    var crossesAntimeridian: Bool { minLongitude > maxLongitude }

    /// Grown outward to whole multiples of `step` degrees (never shrunk), so the edges and centre
    /// sent to the server say nothing exact about where the map is looking (e.g. the person's
    /// location or one of their private sightings).
    func snappedOutward(step: Double = 0.01) -> GeoRect {
        let cells = 1 / step
        let down = { (value: Double) in (value * cells).rounded(.down) / cells }
        let up = { (value: Double) in (value * cells).rounded(.up) / cells }
        var snapped = GeoRect(
            minLatitude: max(down(minLatitude), -90),
            minLongitude: max(down(minLongitude), -180),
            maxLatitude: min(up(maxLatitude), 90),
            maxLongitude: min(up(maxLongitude), 180)
        )
        // Across the antimeridian, growing both sides can make them meet: that is the whole world.
        if crossesAntimeridian, snapped.minLongitude <= snapped.maxLongitude {
            snapped.minLongitude = -180
            snapped.maxLongitude = 180
        }
        return snapped
    }

    /// Wraps a longitude into [-180, 180).
    static func wrapped(_ longitude: Double) -> Double {
        var lon = (longitude + 180).truncatingRemainder(dividingBy: 360)
        if lon < 0 { lon += 360 }
        return lon - 180
    }
}

/// Another person's public sighting, as drawn on the map.
struct PublicSightingRow: Identifiable, Equatable, Sendable {
    var id: UUID { sightingID }
    var sightingID: UUID
    var catID: UUID
    var ownerID: UUID
    var coordinate: CLLocationCoordinate2D
    var capturedAt: Date
    var areaName: String?
    var stickerURL: URL?
    var catName: String?
    var displayName: String?

    static func == (a: PublicSightingRow, b: PublicSightingRow) -> Bool {
        a.sightingID == b.sightingID && a.catID == b.catID && a.ownerID == b.ownerID
            && a.coordinate.latitude == b.coordinate.latitude
            && a.coordinate.longitude == b.coordinate.longitude
            && a.capturedAt == b.capturedAt && a.areaName == b.areaName
            && a.stickerURL == b.stickerURL && a.catName == b.catName && a.displayName == b.displayName
    }
}

/// One sighting of a public cat, for the read-only cat view.
struct PublicSightingDetail: Identifiable, Equatable, Sendable {
    var id: UUID
    var capturedAt: Date
    var areaName: String?
    var stickerURL: URL?
    var photoURL: URL?
}

/// A public cat with its sightings (newest first), for the read-only cat view.
struct PublicCatDetail: Equatable, Sendable {
    var catID: UUID
    var ownerID: UUID
    var name: String?
    var displayName: String?
    var coverSightingID: UUID?
    var sightings: [PublicSightingDetail]
}

struct BlockedUser: Identifiable, Equatable, Sendable {
    var id: UUID { userID }
    var userID: UUID
    /// Nil when the person has no profile any more.
    var displayName: String?
}

enum ReportReason: String, CaseIterable, Sendable {
    case notACat = "Not a cat"
    case inappropriate = "Inappropriate"
    case privateInformation = "Shows private information"
    case other = "Other"
}

enum PublicStoreError: Error, Equatable {
    /// Someone else already has this display name (case-insensitively).
    case displayNameTaken
}

/// The public map server. Every call signs in anonymously first if there is no session.
protocol PublicStore: Sendable {
    /// Creates or renames the caller's profile and returns the user id it was saved under.
    /// Throws `PublicStoreError.displayNameTaken`.
    @discardableResult
    func upsertProfile(displayName: String) async throws -> UUID
    /// True when nobody else has `displayName` (case-insensitively). The caller's own name counts as available.
    func displayNameAvailable(_ displayName: String) async throws -> Bool

    func upsertCat(_ cat: LocalPublicCat) async throws
    /// Uploads both images, then writes the row. `blurred` must be `LocationBlur.blurred` output.
    func uploadSighting(
        _ sighting: LocalPublicSighting, blurred: CLLocationCoordinate2D?, areaName: String?,
        photo: Data, sticker: Data
    ) async throws
    /// Removes the sighting and its files, if it is on the server under `catID`.
    func deleteSighting(id: UUID, catID: UUID) async throws
    /// Removes the cat, its sightings and their files.
    func deleteCat(id: UUID) async throws

    /// Other people's visible sightings in `rect`, newest first.
    func fetchInRect(_ rect: GeoRect) async throws -> [PublicSightingRow]
    /// Nil when the cat is gone or hidden.
    func fetchCat(ownerID: UUID, catID: UUID) async throws -> PublicCatDetail?
    /// Reporting the same cat twice is not an error.
    func report(ownerID: UUID, catID: UUID, reason: ReportReason) async throws
    func block(userID: UUID) async throws
    func unblock(userID: UUID) async throws
    func blockedUsers() async throws -> [BlockedUser]
    /// Removes the caller's files, rows and account, then signs out. Does nothing without a session.
    func deleteMyData() async throws
}
