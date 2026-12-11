import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import CatCatcher

@MainActor
@Suite struct SeenBeforeRankingTests {
    let container: ModelContainer
    let context: ModelContext

    /// Reference point the user is standing at.
    let here = CLLocation(latitude: 51.5000, longitude: -0.1200)

    init() throws {
        container = try ModelContainer(
            for: Cat.self, Sighting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
    }

    /// A coordinate roughly `meters` north of `here`.
    private func north(of origin: CLLocation, meters: Double) -> (Double, Double) {
        let degreesPerMeter = 1.0 / 111_320.0
        return (origin.coordinate.latitude + meters * degreesPerMeter, origin.coordinate.longitude)
    }

    /// Makes a cat with one sighting per entry; a nil distance means an unlocated sighting.
    private func makeCat(_ name: String, sightings: [(metersAway: Double?, at: TimeInterval)]) -> Cat {
        let cat = Cat(name: name)
        context.insert(cat)
        for entry in sightings {
            let coordinate = entry.metersAway.map { north(of: here, meters: $0) }
            cat.sightings.append(Sighting(
                capturedAt: Date(timeIntervalSince1970: entry.at),
                latitude: coordinate?.0,
                longitude: coordinate?.1,
                photoFilename: "p.jpg",
                stickerFilename: "s.png",
                isCutout: true
            ))
        }
        return cat
    }

    @Test func nearestCatFirst() {
        let a = makeCat("A", sightings: [(50, 1_000)])
        let b = makeCat("B", sightings: [(2_000, 9_000)])
        let ranked = rankCatsForSeenBefore([b, a], near: here)
        #expect(ranked.map(\.name) == ["A", "B"])
    }

    @Test func usesClosestSightingOfEachCat() {
        let a = makeCat("A", sightings: [(5_000, 1_000), (10, 2_000)])
        let b = makeCat("B", sightings: [(100, 3_000)])
        let ranked = rankCatsForSeenBefore([b, a], near: here)
        #expect(ranked.map(\.name) == ["A", "B"])
    }

    @Test func unlocatedCatsGoLastByRecency() {
        let olderUnlocated = makeCat("OldUnlocated", sightings: [(nil, 1_000)])
        let newerUnlocated = makeCat("NewUnlocated", sightings: [(nil, 5_000)])
        let far = makeCat("Far", sightings: [(3_000, 500)])
        let near = makeCat("Near", sightings: [(20, 200)])
        let ranked = rankCatsForSeenBefore([olderUnlocated, far, newerUnlocated, near], near: here)
        #expect(ranked.map(\.name) == ["Near", "Far", "NewUnlocated", "OldUnlocated"])
    }

    @Test func nilLocationFallsBackToRecency() {
        let oldest = makeCat("Oldest", sightings: [(10, 1_000)])
        let newest = makeCat("Newest", sightings: [(5_000, 9_000)])
        let middle = makeCat("Middle", sightings: [(nil, 5_000)])
        let ranked = rankCatsForSeenBefore([oldest, middle, newest], near: nil)
        #expect(ranked.map(\.name) == ["Newest", "Middle", "Oldest"])
    }
}
