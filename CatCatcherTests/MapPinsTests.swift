import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import CatCatcher

@MainActor
@Suite struct MapPinsTests {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Cat.self, Sighting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
    }

    private func sighting(
        of cat: Cat, latitude: Double? = 51.5, longitude: Double? = -0.12, sticker: String = "s.png"
    ) -> Sighting {
        let sighting = Sighting(
            cat: cat, latitude: latitude, longitude: longitude,
            photoFilename: "p.jpg", stickerFilename: sticker, isCutout: true
        )
        context.insert(sighting)
        return sighting
    }

    private func cat() -> Cat {
        let cat = Cat()
        context.insert(cat)
        return cat
    }

    @Test func pinsSkipUnlocatedSightings() {
        let tom = cat()
        let located = sighting(of: tom)
        let unlocated = sighting(of: tom, latitude: nil, longitude: nil)

        let pins = mapPins(from: [located, unlocated], onlyCat: nil)

        #expect(pins.map(\.id) == [located.id])
        #expect(pins.first?.coordinate.latitude == 51.5)
        #expect(pins.first?.coordinate.longitude == -0.12)
        #expect(pins.first?.catID == tom.id)
    }

    @Test func pinsFilterToOneCat() {
        let tom = cat()
        let ginger = cat()
        let tomSighting = sighting(of: tom)
        let gingerSighting = sighting(of: ginger)

        #expect(Set(mapPins(from: [tomSighting, gingerSighting], onlyCat: nil).map(\.id))
            == [tomSighting.id, gingerSighting.id])
        #expect(mapPins(from: [tomSighting, gingerSighting], onlyCat: ginger.id).map(\.id)
            == [gingerSighting.id])
    }

    @Test func pinsUseOwnStickerPerSighting() {
        let tom = cat()
        let first = sighting(of: tom, sticker: "first.png")
        let second = sighting(of: tom, latitude: 51.6, sticker: "second.png")

        let stickers = Dictionary(
            uniqueKeysWithValues: mapPins(from: [first, second], onlyCat: nil).map { ($0.id, $0.stickerFilename) }
        )

        #expect(stickers == [first.id: "first.png", second.id: "second.png"])
    }
}
