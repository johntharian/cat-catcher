import Foundation
import SwiftData

@Model
final class Cat {
    @Attribute(.unique) var id: UUID
    var name: String?
    var notes: String?
    var coverSightingID: UUID?
    var createdAt: Date
    /// Shown on the public map. Defaults to false so v1 stores migrate with every cat private.
    var isPublic: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \Sighting.cat)
    var sightings: [Sighting]

    init(
        id: UUID = UUID(),
        name: String? = nil,
        notes: String? = nil,
        coverSightingID: UUID? = nil,
        createdAt: Date = .now,
        sightings: [Sighting] = []
    ) {
        self.id = id
        self.name = name
        self.notes = notes
        self.coverSightingID = coverSightingID
        self.createdAt = createdAt
        self.sightings = sightings
    }

    /// The name to show; "Unnamed" when the name is missing or blank.
    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unnamed" : trimmed
    }

    /// The chosen cover sighting, or the earliest sighting when none is chosen
    /// or the chosen one no longer belongs to this cat.
    var coverSighting: Sighting? {
        if let coverSightingID, let chosen = sightings.first(where: { $0.id == coverSightingID }) {
            return chosen
        }
        return sightings.min { $0.capturedAt < $1.capturedAt }
    }

    /// When this cat was most recently seen.
    var lastSeen: Date? {
        sightings.map(\.capturedAt).max()
    }
}
