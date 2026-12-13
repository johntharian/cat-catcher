import CoreLocation
import Foundation

/// A local public cat, as the sync sees it. Notes are deliberately absent: they never leave the phone.
struct LocalPublicCat: Equatable, Sendable {
    var id: UUID
    var name: String
    var coverSightingID: UUID?
    var sightings: [LocalPublicSighting]
}

/// A sighting of a local public cat. `coordinate` is exact; only its blurred form is uploaded.
struct LocalPublicSighting: Equatable, Sendable {
    var id: UUID
    var catID: UUID
    var capturedAt: Date
    var coordinate: CLLocationCoordinate2D?
    var photoFilename: String
    var stickerFilename: String

    static func == (a: LocalPublicSighting, b: LocalPublicSighting) -> Bool {
        a.id == b.id && a.catID == b.catID && a.capturedAt == b.capturedAt
            && a.coordinate?.latitude == b.coordinate?.latitude
            && a.coordinate?.longitude == b.coordinate?.longitude
            && a.photoFilename == b.photoFilename && a.stickerFilename == b.stickerFilename
    }
}

/// What the phone believes is on the server for a cat (a `RemoteCatRecord`).
struct RemoteCatSnapshot: Equatable, Sendable {
    var catID: UUID
    var ownerID: UUID
    var name: String
    var coverSightingID: UUID?
}

/// What the phone believes is on the server for a sighting (a `RemoteSightingRecord`).
struct RemoteSightingSnapshot: Equatable, Sendable {
    var sightingID: UUID
    var catID: UUID
    var ownerID: UUID
}

enum SyncAction: Equatable, Sendable {
    case upsertCat(LocalPublicCat)
    case uploadSighting(LocalPublicSighting)
    /// `catID` is the cat the sighting is under on the server; the delete only matches that pair,
    /// so it never removes a sighting that was just re-uploaded under another cat.
    case deleteSighting(id: UUID, catID: UUID)
    case deleteCat(id: UUID)

    /// The local cat this action is about (for per-cat status).
    var catID: UUID {
        switch self {
        case .upsertCat(let cat): cat.id
        case .uploadSighting(let sighting): sighting.catID
        case .deleteSighting(_, let catID): catID
        case .deleteCat(let id): id
        }
    }
}

/// Compares local public cats with the server records and lists what to send.
enum SyncPlanner {
    /// Owners of records that aren't `ownerID`: users from a lost session (see `SyncEngine`).
    static func otherOwners(
        remoteCats: [RemoteCatSnapshot], remoteSightings: [RemoteSightingSnapshot], ownerID: UUID
    ) -> Set<UUID> {
        Set(remoteCats.map(\.ownerID) + remoteSightings.map(\.ownerID)).subtracting([ownerID])
    }

    /// Order: cat upserts → sighting uploads → sighting deletes → cat deletes.
    /// - A sighting whose cat changed is an upload (under the new cat) plus a delete (under the old one).
    /// - Sightings of a cat that is itself being deleted get no delete of their own: the server
    ///   cascades them and `deleteCat` removes their files.
    /// - Records with another owner (an earlier session) are ignored, never deleted remotely.
    static func plan(
        local: [LocalPublicCat],
        remoteCats: [RemoteCatSnapshot],
        remoteSightings: [RemoteSightingSnapshot],
        ownerID: UUID
    ) -> [SyncAction] {
        let remoteCatsByID = Dictionary(
            remoteCats.filter { $0.ownerID == ownerID }.map { ($0.catID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let remoteSightingsByID = Dictionary(
            remoteSightings.filter { $0.ownerID == ownerID }.map { ($0.sightingID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let localCatIDs = Set(local.map(\.id))
        let localSightingCats = Dictionary(
            local.flatMap(\.sightings).map { ($0.id, $0.catID) },
            uniquingKeysWith: { first, _ in first }
        )

        var upserts: [SyncAction] = []
        var uploads: [SyncAction] = []
        for cat in local {
            let remote = remoteCatsByID[cat.id]
            if remote?.name != cat.name || remote?.coverSightingID != cat.coverSightingID {
                upserts.append(.upsertCat(cat))
            }
            for sighting in cat.sightings where remoteSightingsByID[sighting.id]?.catID != sighting.catID {
                uploads.append(.uploadSighting(sighting))
            }
        }

        let catDeletes = remoteCatsByID.values
            .filter { !localCatIDs.contains($0.catID) }
            .sorted { $0.catID.uuidString < $1.catID.uuidString }
        let deletedCatIDs = Set(catDeletes.map(\.catID))

        let sightingDeletes = remoteSightingsByID.values
            .filter { localSightingCats[$0.sightingID] != $0.catID && !deletedCatIDs.contains($0.catID) }
            .sorted { $0.sightingID.uuidString < $1.sightingID.uuidString }

        return upserts + uploads
            + sightingDeletes.map { .deleteSighting(id: $0.sightingID, catID: $0.catID) }
            + catDeletes.map { .deleteCat(id: $0.catID) }
    }
}
