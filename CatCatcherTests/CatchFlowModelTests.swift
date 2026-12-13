import CoreGraphics
import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import CatCatcher

// MARK: - Fakes and helpers

private struct MaskerFailed: Error {}

private struct FakeMasker: SubjectMasking {
    enum Behaviour: Sendable { case subject, noSubject, fail }
    let behaviour: Behaviour

    func maskedSubject(from image: CGImage) async throws -> CGImage? {
        switch behaviour {
        case .subject: return solidImage(width: 40, height: 30)
        case .noSubject: return nil
        case .fail: throw MaskerFailed()
        }
    }
}

/// Counts place-name lookups.
private actor LookupCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

private func solidImage(width: Int, height: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(red: 0.9, green: 0.5, blue: 0.2, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

// MARK: - Tests

@MainActor
@Suite struct CatchFlowModelTests {
    let container: ModelContainer
    let context: ModelContext
    let directory: URL
    let repository: CatRepository

    let here = CLLocation(latitude: 51.5, longitude: -0.12)

    init() throws {
        container = try ModelContainer(
            for: Cat.self, Sighting.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatchFlowModelTests-\(UUID().uuidString)", isDirectory: true)
        repository = CatRepository(context: context, images: ImageStore(directory: directory))
    }

    private func makeModel(
        _ behaviour: FakeMasker.Behaviour = .subject,
        placeNameTimeout: Duration = .seconds(5),
        placeName: @escaping @Sendable (CLLocation) async -> String? = { _ in "Baker Street, London" }
    ) -> CatchFlowModel {
        CatchFlowModel(
            stickerMaker: StickerMaker(masker: FakeMasker(behaviour: behaviour)),
            repository: repository,
            placeName: placeName,
            placeNameTimeout: placeNameTimeout
        )
    }

    private var photo: CGImage { solidImage(width: 64, height: 48) }

    private func allCats() throws -> [Cat] { try context.fetch(FetchDescriptor<Cat>()) }

    @Test func startsAtCamera() {
        let model = makeModel()
        #expect(model.step == .camera)
        #expect(model.sticker == nil)
    }

    @Test func cutoutGoesToReveal() async {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)

        #expect(model.step == .reveal)
        #expect(model.isCutout)
        #expect(model.sticker != nil)
    }

    @Test func noSubjectGoesToNoSubject() async {
        let model = makeModel(.noSubject)
        await model.photoTaken(photo, at: here)

        #expect(model.step == .noSubject)
        #expect(model.sticker == nil)
    }

    @Test func maskerFailureGoesToNoSubject() async {
        let model = makeModel(.fail)
        await model.photoTaken(photo, at: here)

        #expect(model.step == .noSubject)
        #expect(model.sticker == nil)
    }

    @Test func useWholePhotoSetsIsCutoutFalse() async throws {
        let model = makeModel(.noSubject)
        await model.photoTaken(photo, at: here)
        model.useWholePhoto()

        #expect(model.step == .reveal)
        #expect(!model.isCutout)
        let sticker = try #require(model.sticker)
        // The whole photo plus its outline on every side.
        #expect(sticker.width > 64 && sticker.height > 48)
    }

    @Test func retakeReturnsToCamera() async {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)
        model.retake()

        #expect(model.step == .camera)
        #expect(model.sticker == nil)
    }

    @Test func newPhotoNeverKeepsAnEarlierShare() async {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)
        model.makePublic = true
        model.retake()
        #expect(!model.makePublic)

        model.makePublic = true
        await model.photoTaken(photo, at: here)
        #expect(!model.makePublic)

        model.makePublic = true
        model.useWholePhoto()
        #expect(!model.makePublic)
    }

    @Test func chooseAssignGoesToAssignInThatMode() async {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)

        model.chooseAssign(.seenBefore)
        #expect(model.step == .assign)
        #expect(model.assignMode == .seenBefore)

        model.backToReveal()
        #expect(model.step == .reveal)
    }

    @Test func saveAsNewCatCreatesCat() async throws {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)
        model.chooseAssign(.newCat)

        try await model.saveAsNewCat(name: "  Mochi ", notes: "Ginger, friendly")

        #expect(model.step == .saved)
        let cats = try allCats()
        #expect(cats.count == 1)
        let cat = try #require(cats.first)
        #expect(model.savedCat?.id == cat.id)
        #expect(cat.name == "Mochi")
        #expect(cat.notes == "Ginger, friendly")
        let sighting = try #require(cat.sightings.first)
        #expect(sighting.isCutout)
        #expect(sighting.latitude == 51.5)
        #expect(sighting.longitude == -0.12)
        #expect(sighting.placeName == "Baker Street, London")
    }

    @Test func blankNameAndNotesSaveAsNil() async throws {
        let model = makeModel(.subject)
        await model.photoTaken(photo, at: here)

        try await model.saveAsNewCat(name: "   ", notes: "")

        let cat = try #require(try allCats().first)
        #expect(cat.name == nil)
        #expect(cat.notes == nil)
        #expect(cat.displayName == "Unnamed")
    }

    @Test func saveAsSightingAppendsToCat() async throws {
        let first = makeModel(.subject)
        await first.photoTaken(photo, at: here)
        try await first.saveAsNewCat(name: "Mochi", notes: nil)
        let cat = try #require(first.savedCat)

        let second = makeModel(.noSubject)
        await second.photoTaken(photo, at: here)
        second.useWholePhoto()
        second.chooseAssign(.seenBefore)
        #expect(second.rankedCats().map(\.id) == [cat.id])

        try await second.saveAsSighting(of: cat)

        #expect(second.step == .saved)
        #expect(second.savedCat?.id == cat.id)
        #expect(try allCats().count == 1)
        #expect(cat.sightings.count == 2)
        #expect(cat.sightings.contains { !$0.isCutout })
    }

    @Test func saveWithoutLocationStillSaves() async throws {
        let counter = LookupCounter()
        let model = makeModel(.subject) { _ in
            await counter.increment()
            return "Should not be used"
        }
        await model.photoTaken(photo, at: nil)

        try await model.saveAsNewCat(name: nil, notes: nil)

        #expect(model.step == .saved)
        let sighting = try #require(try allCats().first?.sightings.first)
        #expect(sighting.coordinate == nil)
        #expect(sighting.placeName == nil)
        #expect(await counter.count == 0)
    }

    @Test func slowPlaceNameDoesNotBlockSave() async throws {
        let model = makeModel(.subject, placeNameTimeout: .milliseconds(100)) { _ in
            try? await Task.sleep(for: .seconds(30))
            return "Too late"
        }
        await model.photoTaken(photo, at: here)

        let start = ContinuousClock.now
        try await model.saveAsNewCat(name: "Mochi", notes: nil)

        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(model.step == .saved)
        let sighting = try #require(try allCats().first?.sightings.first)
        #expect(sighting.placeName == nil)
        #expect(sighting.latitude == 51.5)
    }

    @Test func rankedCatsWithoutLocationAreMostRecentFirst() async throws {
        let older = makeModel(.subject)
        await older.photoTaken(photo, at: nil)
        try await older.saveAsNewCat(name: "Older", notes: nil)
        let newer = makeModel(.subject)
        await newer.photoTaken(photo, at: nil)
        try await newer.saveAsNewCat(name: "Newer", notes: nil)

        let model = makeModel(.subject)
        await model.photoTaken(photo, at: nil)

        #expect(model.rankedCats().map(\.displayName) == ["Newer", "Older"])
    }
}
