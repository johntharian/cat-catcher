import Foundation
import SwiftData

/// A cat as it is on the public map server right now (as far as this phone knows).
/// Outlives the local cat, so a delete made offline is still sent later.
@Model
final class RemoteCatRecord {
    @Attribute(.unique) var catID: UUID
    var ownerID: UUID
    var name: String
    var coverSightingID: UUID?

    init(catID: UUID, ownerID: UUID, name: String, coverSightingID: UUID?) {
        self.catID = catID
        self.ownerID = ownerID
        self.name = name
        self.coverSightingID = coverSightingID
    }
}

/// A sighting as it is on the public map server right now.
@Model
final class RemoteSightingRecord {
    @Attribute(.unique) var sightingID: UUID
    var catID: UUID
    var ownerID: UUID

    init(sightingID: UUID, catID: UUID, ownerID: UUID) {
        self.sightingID = sightingID
        self.catID = catID
        self.ownerID = ownerID
    }
}

/// Every model in the app's store. Adding a model or a property with a default value
/// keeps existing stores opening through SwiftData's automatic lightweight migration.
enum AppModels {
    static var all: [any PersistentModel.Type] {
        [Cat.self, Sighting.self, RemoteCatRecord.self, RemoteSightingRecord.self]
    }

    static var schema: Schema { Schema(all) }
}
