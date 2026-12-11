import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import CatCatcher

private func makeImage() -> CGImage {
    let context = CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    return context.makeImage()!
}

private struct StickerSaveFailed: Error {}

/// Writes photos for real but always fails to save the sticker.
private final class FailingStickerStore: ImageStoring {
    let wrapped: ImageStore

    init(wrapping wrapped: ImageStore) {
        self.wrapped = wrapped
    }

    func savePhoto(_ image: CGImage) throws -> String { try wrapped.savePhoto(image) }
    func saveSticker(_ image: CGImage) throws -> String { throw StickerSaveFailed() }
    func loadImage(named name: String) -> CGImage? { wrapped.loadImage(named: name) }
    func loadThumbnail(named name: String, maxPixelSize: Int) -> CGImage? {
        wrapped.loadThumbnail(named: name, maxPixelSize: maxPixelSize)
    }
    func delete(named name: String) { wrapped.delete(named: name) }
}

@MainActor
@Suite struct CatRepositoryTests {
    let container: ModelContainer
    let context: ModelContext
    let directory: URL
    let images: ImageStore
    let repository: CatRepository

    init() throws {
        container = try ModelContainer(
            for: Cat.self, Sighting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatRepositoryTests-\(UUID().uuidString)", isDirectory: true)
        images = ImageStore(directory: directory)
        repository = CatRepository(context: context, images: images)
    }

    private func draft(
        at seconds: TimeInterval = 1_000,
        latitude: Double? = 51.5,
        longitude: Double? = -0.12
    ) -> SightingDraft {
        SightingDraft(
            photo: makeImage(), sticker: makeImage(), isCutout: true,
            capturedAt: Date(timeIntervalSince1970: seconds),
            latitude: latitude, longitude: longitude, placeName: "Somewhere"
        )
    }

    private func fileExists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }

    private func filesInDirectory() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    private func catCount() throws -> Int { try context.fetchCount(FetchDescriptor<Cat>()) }
    private func sightingCount() throws -> Int { try context.fetchCount(FetchDescriptor<Sighting>()) }

    @Test func createCatStoresFilesAndRecord() throws {
        let cat = try repository.createCat(name: "Mochi", notes: "Fluffy", firstSighting: draft())

        #expect(try catCount() == 1)
        #expect(try sightingCount() == 1)
        #expect(cat.name == "Mochi")
        #expect(cat.notes == "Fluffy")
        let sighting = try #require(cat.sightings.first)
        #expect(sighting.cat?.id == cat.id)
        #expect(sighting.placeName == "Somewhere")
        #expect(sighting.isCutout)
        #expect(sighting.capturedAt == Date(timeIntervalSince1970: 1_000))
        #expect(sighting.photoFilename.hasSuffix(".jpg"))
        #expect(sighting.stickerFilename.hasSuffix(".png"))
        #expect(fileExists(sighting.photoFilename))
        #expect(fileExists(sighting.stickerFilename))
    }

    @Test func createCatWithoutLocationSaves() throws {
        let cat = try repository.createCat(
            name: nil, notes: nil, firstSighting: draft(latitude: nil, longitude: nil)
        )
        #expect(try catCount() == 1)
        let sighting = try #require(cat.sightings.first)
        #expect(sighting.coordinate == nil)
        #expect(cat.displayName == "Unnamed")
    }

    @Test func addSightingAppends() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        #expect(cat.sightings.count == 1)

        let added = try repository.addSighting(draft(at: 2_000), to: cat)

        #expect(cat.sightings.count == 2)
        #expect(added.cat?.id == cat.id)
        #expect(try catCount() == 1)
        #expect(try sightingCount() == 2)
        #expect(fileExists(added.photoFilename))
        #expect(fileExists(added.stickerFilename))
    }

    @Test func deleteNonLastSighting() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let second = try repository.addSighting(draft(at: 2_000), to: cat)
        let photo = second.photoFilename
        let sticker = second.stickerFilename

        let outcome = try repository.deleteSighting(second)

        #expect(outcome == .sightingRemoved)
        #expect(!fileExists(photo))
        #expect(!fileExists(sticker))
        #expect(try catCount() == 1)
        #expect(try sightingCount() == 1)
        #expect(cat.sightings.count == 1)
    }

    @Test func deleteLastSightingRemovesCat() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft())
        let catID = cat.id
        let sighting = try #require(cat.sightings.first)
        let photo = sighting.photoFilename
        let sticker = sighting.stickerFilename

        let outcome = try repository.deleteSighting(sighting)

        #expect(outcome == .catRemoved(catID: catID))
        #expect(try catCount() == 0)
        #expect(try sightingCount() == 0)
        #expect(!fileExists(photo))
        #expect(!fileExists(sticker))
    }

    @Test func moveLastSightingRemovesSourceCat() throws {
        let source = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let target = try repository.createCat(name: "Biscuit", notes: nil, firstSighting: draft(at: 2_000))
        let sourceID = source.id
        let moved = try #require(source.sightings.first)

        let outcome = try repository.moveSighting(moved, to: target)

        #expect(outcome == .catRemoved(catID: sourceID))
        let cats = try context.fetch(FetchDescriptor<Cat>())
        #expect(cats.map(\.id) == [target.id])
        #expect(try sightingCount() == 2)
        #expect(target.sightings.count == 2)
        #expect(target.sightings.contains { $0.id == moved.id })
        #expect(moved.cat?.id == target.id)
        #expect(fileExists(moved.photoFilename))
        #expect(fileExists(moved.stickerFilename))
    }

    @Test func moveNonLastSightingKeepsSourceCat() throws {
        let source = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let moved = try repository.addSighting(draft(at: 1_500), to: source)
        let target = try repository.createCat(name: "Biscuit", notes: nil, firstSighting: draft(at: 2_000))

        let outcome = try repository.moveSighting(moved, to: target)

        #expect(outcome == .sightingRemoved)
        #expect(try catCount() == 2)
        #expect(source.sightings.count == 1)
        #expect(target.sightings.count == 2)
        #expect(moved.cat?.id == target.id)
    }

    @Test func moveToSameCatIsNoOp() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let sighting = try #require(cat.sightings.first)

        let outcome = try repository.moveSighting(sighting, to: cat)

        #expect(outcome == .sightingRemoved)
        #expect(try catCount() == 1)
        #expect(try sightingCount() == 1)
        #expect(cat.sightings.count == 1)
        #expect(sighting.cat?.id == cat.id)
        #expect(fileExists(sighting.photoFilename))
    }

    @Test func moveClearsSourceCoverIfNeeded() throws {
        let source = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let earliest = try #require(source.sightings.first)
        let cover = try repository.addSighting(draft(at: 3_000), to: source)
        _ = try repository.addSighting(draft(at: 2_000), to: source)
        try repository.setCover(cover, for: source)
        #expect(source.coverSighting?.id == cover.id)
        let target = try repository.createCat(name: "Biscuit", notes: nil, firstSighting: draft(at: 500))

        _ = try repository.moveSighting(cover, to: target)

        #expect(source.coverSightingID == nil)
        #expect(source.coverSighting?.id == earliest.id)
        // The target keeps its own cover (its earliest sighting), not the moved one.
        #expect(target.coverSighting?.id != cover.id)
    }

    @Test func deleteCoverSightingClearsCover() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let cover = try repository.addSighting(draft(at: 2_000), to: cat)
        try repository.setCover(cover, for: cat)

        _ = try repository.deleteSighting(cover)

        #expect(cat.coverSightingID == nil)
    }

    @Test func setCoverRejectsSightingFromAnotherCat() throws {
        let mochi = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let biscuit = try repository.createCat(name: "Biscuit", notes: nil, firstSighting: draft(at: 2_000))
        let foreign = try #require(biscuit.sightings.first)

        #expect(throws: CatRepositoryError.sightingNotInCat) {
            try repository.setCover(foreign, for: mochi)
        }
        #expect(mochi.coverSightingID == nil)
    }

    @Test func deleteCatRemovesAllFiles() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        _ = try repository.addSighting(draft(at: 2_000), to: cat)
        _ = try repository.addSighting(draft(at: 3_000), to: cat)
        let filenames = cat.sightings.flatMap { [$0.photoFilename, $0.stickerFilename] }
        #expect(filenames.count == 6)
        #expect(filenames.allSatisfy(fileExists))

        try repository.deleteCat(cat)

        #expect(filenames.allSatisfy { !fileExists($0) })
        #expect(filesInDirectory().isEmpty)
        #expect(try catCount() == 0)
        #expect(try sightingCount() == 0)
    }

    @Test func failedSaveLeavesNoOrphans() throws {
        let failing = CatRepository(context: context, images: FailingStickerStore(wrapping: images))

        #expect(throws: StickerSaveFailed.self) {
            _ = try failing.createCat(name: "Mochi", notes: nil, firstSighting: draft())
        }
        #expect(filesInDirectory().isEmpty)
        #expect(try catCount() == 0)
        #expect(try sightingCount() == 0)
    }

    @Test func failedAddSightingLeavesNoOrphans() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft())
        let existing = Set(filesInDirectory())
        let failing = CatRepository(context: context, images: FailingStickerStore(wrapping: images))

        #expect(throws: StickerSaveFailed.self) {
            _ = try failing.addSighting(draft(at: 2_000), to: cat)
        }
        #expect(Set(filesInDirectory()) == existing)
        #expect(try sightingCount() == 1)
        #expect(cat.sightings.count == 1)
    }

    @Test func catsSortedByRecentSighting() throws {
        let old = try repository.createCat(name: "Old", notes: nil, firstSighting: draft(at: 1_000))
        let recent = try repository.createCat(name: "Recent", notes: nil, firstSighting: draft(at: 2_000))
        let middle = try repository.createCat(name: "Middle", notes: nil, firstSighting: draft(at: 1_500))
        // A new sighting makes Old the most recently seen.
        _ = try repository.addSighting(draft(at: 5_000), to: old)

        let sorted = try repository.allCatsByRecentSighting()

        #expect(sorted.map(\.id) == [old.id, recent.id, middle.id])
    }

    @Test func wouldRemoveCatOnlyForLastSighting() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft(at: 1_000))
        let first = try #require(cat.sightings.first)
        #expect(repository.wouldRemoveCat(removing: first))

        let second = try repository.addSighting(draft(at: 2_000), to: cat)
        #expect(!repository.wouldRemoveCat(removing: first))
        #expect(!repository.wouldRemoveCat(removing: second))
    }

    @Test func updateChangesNameAndNotes() throws {
        let cat = try repository.createCat(name: "Mochi", notes: nil, firstSighting: draft())

        try repository.update(cat, name: "Mochi II", notes: "Likes boxes")

        let fetched = try #require(try context.fetch(FetchDescriptor<Cat>()).first)
        #expect(fetched.name == "Mochi II")
        #expect(fetched.notes == "Likes boxes")
    }
}
