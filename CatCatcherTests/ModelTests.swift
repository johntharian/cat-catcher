import Foundation
import SwiftData
import Testing
@testable import CatCatcher

@MainActor
@Suite struct ModelTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Cat.self, Sighting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
    }

    private func makeSighting(at date: Date) -> Sighting {
        Sighting(capturedAt: date, photoFilename: "p.jpg", stickerFilename: "s.png", isCutout: true)
    }

    @Test func displayNameFallsBackToUnnamed() {
        let cat = Cat(name: "  ")
        #expect(cat.displayName == "Unnamed")
        cat.name = nil
        #expect(cat.displayName == "Unnamed")
        cat.name = "Mochi"
        #expect(cat.displayName == "Mochi")
    }

    @Test func coverFallsBackToEarliest() throws {
        let cat = Cat()
        context.insert(cat)
        let earlier = makeSighting(at: Date(timeIntervalSince1970: 1_000))
        let later = makeSighting(at: Date(timeIntervalSince1970: 2_000))
        cat.sightings.append(later)
        cat.sightings.append(earlier)
        try context.save()

        #expect(cat.coverSighting?.id == earlier.id)

        cat.coverSightingID = later.id
        #expect(cat.coverSighting?.id == later.id)

        cat.sightings.removeAll { $0.id == later.id }
        context.delete(later)
        try context.save()
        #expect(cat.coverSighting?.id == earlier.id)
    }

    @Test func lastSeenIsLatestCapture() {
        let cat = Cat()
        context.insert(cat)
        #expect(cat.lastSeen == nil)
        cat.sightings.append(makeSighting(at: Date(timeIntervalSince1970: 2_000)))
        cat.sightings.append(makeSighting(at: Date(timeIntervalSince1970: 1_000)))
        #expect(cat.lastSeen == Date(timeIntervalSince1970: 2_000))
    }

    @Test func coordinateRequiresBothValues() {
        let sighting = makeSighting(at: .now)
        #expect(sighting.coordinate == nil)
        sighting.latitude = 51.5
        #expect(sighting.coordinate == nil)
        sighting.longitude = -0.12
        #expect(sighting.coordinate?.latitude == 51.5)
        #expect(sighting.coordinate?.longitude == -0.12)
    }

    @Test func deletingCatCascadesToSightings() throws {
        let cat = Cat()
        context.insert(cat)
        cat.sightings.append(makeSighting(at: .now))
        try context.save()
        context.delete(cat)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Sighting>()) == 0)
    }
}
