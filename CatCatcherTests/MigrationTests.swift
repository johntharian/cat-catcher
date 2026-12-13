import Foundation
import SwiftData
import Testing
@testable import CatCatcher

/// The schema exactly as shipped in v1 (before the public map), used to write a v1 store.
enum CatCatcherSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Cat.self, Sighting.self] }

    @Model
    final class Cat {
        @Attribute(.unique) var id: UUID
        var name: String?
        var notes: String?
        var coverSightingID: UUID?
        var createdAt: Date
        @Relationship(deleteRule: .cascade, inverse: \Sighting.cat)
        var sightings: [Sighting]

        init(id: UUID, name: String?, notes: String?) {
            self.id = id
            self.name = name
            self.notes = notes
            self.coverSightingID = nil
            self.createdAt = .now
            self.sightings = []
        }
    }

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

        init(id: UUID) {
            self.id = id
            self.capturedAt = .now
            self.latitude = 12.97
            self.longitude = 77.59
            self.placeName = "MG Road, Bengaluru"
            self.photoFilename = "p.jpg"
            self.stickerFilename = "s.png"
            self.isCutout = true
        }
    }
}

@MainActor
@Suite struct MigrationTests {
    @Test func v1StoreOpens() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("default.store")
        let catID = UUID()
        let sightingID = UUID()

        do {
            let v1 = try ModelContainer(
                for: Schema(versionedSchema: CatCatcherSchemaV1.self),
                configurations: ModelConfiguration(url: url)
            )
            let context = ModelContext(v1)
            let cat = CatCatcherSchemaV1.Cat(id: catID, name: "Mochi", notes: "Likes the porch")
            context.insert(cat)
            cat.sightings.append(CatCatcherSchemaV1.Sighting(id: sightingID))
            try context.save()
        }

        let current = try ModelContainer(for: AppModels.schema, configurations: ModelConfiguration(url: url))
        let cats = try current.mainContext.fetch(FetchDescriptor<Cat>())
        #expect(cats.count == 1)
        let cat = try #require(cats.first)
        #expect(cat.id == catID)
        #expect(cat.name == "Mochi")
        #expect(cat.notes == "Likes the porch")
        #expect(cat.isPublic == false)
        #expect(cat.sightings.map(\.id) == [sightingID])
        #expect(try current.mainContext.fetch(FetchDescriptor<RemoteCatRecord>()).isEmpty)
    }
}
