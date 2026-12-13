import CoreLocation
import Foundation
import Testing
@testable import CatCatcher

@Suite struct SyncPlannerTests {
    let owner = UUID()

    private func sighting(_ id: UUID = UUID(), cat: UUID) -> LocalPublicSighting {
        LocalPublicSighting(
            id: id, catID: cat, capturedAt: Date(timeIntervalSince1970: 1_000),
            coordinate: CLLocationCoordinate2D(latitude: 12.97, longitude: 77.59),
            photoFilename: "p.jpg", stickerFilename: "s.png"
        )
    }

    private func remote(_ cat: LocalPublicCat) -> RemoteCatSnapshot {
        RemoteCatSnapshot(catID: cat.id, ownerID: owner, name: cat.name, coverSightingID: cat.coverSightingID)
    }

    private func remote(_ s: LocalPublicSighting) -> RemoteSightingSnapshot {
        RemoteSightingSnapshot(sightingID: s.id, catID: s.catID, ownerID: owner)
    }

    /// A public cat with two sightings, already on the server.
    private func syncedCat() -> (LocalPublicCat, [RemoteCatSnapshot], [RemoteSightingSnapshot]) {
        let catID = UUID()
        let sightings = [sighting(cat: catID), sighting(cat: catID)]
        let cat = LocalPublicCat(id: catID, name: "Mochi", coverSightingID: sightings[0].id, sightings: sightings)
        return (cat, [remote(cat)], sightings.map(remote))
    }

    @Test func newPublicCatUploadsCatThenEverySighting() {
        let catID = UUID()
        let sightings = [sighting(cat: catID), sighting(cat: catID)]
        let cat = LocalPublicCat(id: catID, name: "Mochi", coverSightingID: nil, sightings: sightings)
        let plan = SyncPlanner.plan(local: [cat], remoteCats: [], remoteSightings: [], ownerID: owner)
        #expect(plan == [.upsertCat(cat), .uploadSighting(sightings[0]), .uploadSighting(sightings[1])])
    }

    @Test func unchangedPlansNothing() {
        let (cat, cats, sightings) = syncedCat()
        #expect(SyncPlanner.plan(local: [cat], remoteCats: cats, remoteSightings: sightings, ownerID: owner).isEmpty)
    }

    @Test func renameUpsertsCat() {
        var (cat, cats, sightings) = syncedCat()
        cat.name = "Biscuit"
        let plan = SyncPlanner.plan(local: [cat], remoteCats: cats, remoteSightings: sightings, ownerID: owner)
        #expect(plan == [.upsertCat(cat)])
    }

    @Test func locallyDeletedCatIsDeletedRemotely() {
        let (cat, cats, sightings) = syncedCat()
        let plan = SyncPlanner.plan(local: [], remoteCats: cats, remoteSightings: sightings, ownerID: owner)
        #expect(plan == [.deleteCat(id: cat.id)])
    }

    @Test func catMadePrivateIsDeletedRemotely() {
        // A private cat is simply absent from `local`, exactly like a deleted one.
        let (cat, cats, sightings) = syncedCat()
        let other = LocalPublicCat(id: UUID(), name: "Other", coverSightingID: nil, sightings: [])
        let plan = SyncPlanner.plan(
            local: [other], remoteCats: cats, remoteSightings: sightings, ownerID: owner
        )
        #expect(plan == [.upsertCat(other), .deleteCat(id: cat.id)])
    }

    @Test func sightingMovedToPrivateCatIsDeleted() {
        var (cat, cats, sightings) = syncedCat()
        let moved = cat.sightings.removeLast()
        let plan = SyncPlanner.plan(local: [cat], remoteCats: cats, remoteSightings: sightings, ownerID: owner)
        #expect(plan == [.deleteSighting(id: moved.id, catID: cat.id)])
    }

    @Test func sightingMovedIntoPublicCatIsUploaded() {
        var (cat, cats, sightings) = syncedCat()
        let arrived = sighting(cat: cat.id)
        cat.sightings.append(arrived)
        let plan = SyncPlanner.plan(local: [cat], remoteCats: cats, remoteSightings: sightings, ownerID: owner)
        #expect(plan == [.uploadSighting(arrived)])
    }

    @Test func sightingMovedBetweenPublicCatsIsUploadThenDelete() {
        var (first, cats, sightings) = syncedCat()
        let (second, secondCats, secondSightings) = syncedCat()
        var target = second
        var moved = first.sightings.removeLast()
        moved.catID = target.id
        target.sightings.append(moved)
        let plan = SyncPlanner.plan(
            local: [first, target], remoteCats: cats + secondCats,
            remoteSightings: sightings + secondSightings, ownerID: owner
        )
        #expect(plan == [.uploadSighting(moved), .deleteSighting(id: moved.id, catID: first.id)])
    }

    @Test func recordsFromAnotherOwnerAreIgnored() {
        let stranger = UUID()
        let plan = SyncPlanner.plan(
            local: [],
            remoteCats: [RemoteCatSnapshot(catID: UUID(), ownerID: stranger, name: "X", coverSightingID: nil)],
            remoteSightings: [RemoteSightingSnapshot(sightingID: UUID(), catID: UUID(), ownerID: stranger)],
            ownerID: owner
        )
        #expect(plan.isEmpty)
    }

    @Test func otherOwnersFindsRecordsFromALostSession() {
        let (_, cats, sightings) = syncedCat()
        #expect(SyncPlanner.otherOwners(remoteCats: cats, remoteSightings: sightings, ownerID: owner).isEmpty)

        let newOwner = UUID()
        #expect(SyncPlanner.otherOwners(remoteCats: cats, remoteSightings: sightings, ownerID: newOwner) == [owner])
        #expect(SyncPlanner.otherOwners(remoteCats: [], remoteSightings: sightings, ownerID: newOwner) == [owner])
    }
}
