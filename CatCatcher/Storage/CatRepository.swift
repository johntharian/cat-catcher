import Foundation
import SwiftData

/// What happened to the sighting's (source) cat after a delete or move.
enum RemovalOutcome: Equatable {
    case sightingRemoved
    case catRemoved(catID: UUID)
}

enum CatRepositoryError: Error, Equatable {
    case sightingNotInCat
}

/// The single place where cats and sightings are created, moved and deleted.
///
/// Rules:
/// - A cat always has at least one sighting: deleting or moving away its last
///   sighting deletes the cat.
/// - No orphaned files: on a failed create/add, files written so far are deleted
///   and the context is rolled back. Deletions save the records first and only
///   then delete the files, so a failed save never leaves records pointing at
///   missing files.
///
/// A failed save rolls back *all* unsaved changes in the context, so callers
/// should not keep unrelated unsaved edits in it.
@MainActor
final class CatRepository {
    private let context: ModelContext
    private let images: any ImageStoring

    init(context: ModelContext, images: any ImageStoring) {
        self.context = context
        self.images = images
    }

    func createCat(name: String?, notes: String?, firstSighting draft: SightingDraft) throws -> Cat {
        try withFiles(of: draft) { photo, sticker in
            let cat = Cat(name: name, notes: notes)
            context.insert(cat)
            cat.sightings.append(makeSighting(draft, photo: photo, sticker: sticker))
            try context.save()
            return cat
        }
    }

    func addSighting(_ draft: SightingDraft, to cat: Cat) throws -> Sighting {
        try withFiles(of: draft) { photo, sticker in
            let sighting = makeSighting(draft, photo: photo, sticker: sticker)
            cat.sightings.append(sighting)
            try context.save()
            return sighting
        }
    }

    /// True when `sighting` is its cat's only sighting, so removing it removes the cat.
    func wouldRemoveCat(removing sighting: Sighting) -> Bool {
        sighting.cat?.sightings.count == 1
    }

    func deleteSighting(_ sighting: Sighting) throws -> RemovalOutcome {
        let files = [sighting.photoFilename, sighting.stickerFilename]
        let outcome: RemovalOutcome
        if let cat = sighting.cat {
            outcome = detach(sighting, from: cat)
        } else {
            outcome = .sightingRemoved
        }
        context.delete(sighting)
        try saveOrRollBack()
        files.forEach(images.delete(named:))
        return outcome
    }

    /// Moves `sighting` to `target`; the outcome describes the source cat.
    /// Moving to the cat it already belongs to does nothing and returns
    /// `.sightingRemoved` (the UI never offers the current cat as a target).
    func moveSighting(_ sighting: Sighting, to target: Cat) throws -> RemovalOutcome {
        guard let source = sighting.cat else {
            target.sightings.append(sighting)
            try saveOrRollBack()
            return .sightingRemoved
        }
        if source === target { return .sightingRemoved }
        // Detach first so deleting an emptied source cat can't cascade to the sighting.
        let outcome = detach(sighting, from: source)
        target.sightings.append(sighting)
        try saveOrRollBack()
        return outcome
    }

    func deleteCat(_ cat: Cat) throws {
        let files = cat.sightings.flatMap { [$0.photoFilename, $0.stickerFilename] }
        context.delete(cat)
        try saveOrRollBack()
        files.forEach(images.delete(named:))
    }

    func setCover(_ sighting: Sighting, for cat: Cat) throws {
        guard cat.sightings.contains(where: { $0.id == sighting.id }) else {
            throw CatRepositoryError.sightingNotInCat
        }
        cat.coverSightingID = sighting.id
        try saveOrRollBack()
    }

    func update(_ cat: Cat, name: String?, notes: String?) throws {
        cat.name = name
        cat.notes = notes
        try saveOrRollBack()
    }

    /// All cats, most recently seen first.
    func allCatsByRecentSighting() throws -> [Cat] {
        try context.fetch(FetchDescriptor<Cat>()).sorted {
            ($0.lastSeen ?? .distantPast) > ($1.lastSeen ?? .distantPast)
        }
    }

    // MARK: - Helpers

    /// Writes the draft's images, runs `body`, and on any failure deletes the
    /// files written so far and rolls back the context.
    private func withFiles<T>(
        of draft: SightingDraft, _ body: (_ photo: String, _ sticker: String) throws -> T
    ) throws -> T {
        var written: [String] = []
        do {
            let photo = try images.savePhoto(draft.photo)
            written.append(photo)
            let sticker = try images.saveSticker(draft.sticker)
            written.append(sticker)
            return try body(photo, sticker)
        } catch {
            context.rollback()
            written.forEach(images.delete(named:))
            throw error
        }
    }

    private func makeSighting(_ draft: SightingDraft, photo: String, sticker: String) -> Sighting {
        Sighting(
            capturedAt: draft.capturedAt,
            latitude: draft.latitude,
            longitude: draft.longitude,
            placeName: draft.placeName,
            photoFilename: photo,
            stickerFilename: sticker,
            isCutout: draft.isCutout
        )
    }

    /// Removes `sighting` from `cat`, clearing the cover if it pointed at it,
    /// and deletes the cat if this was its last sighting.
    private func detach(_ sighting: Sighting, from cat: Cat) -> RemovalOutcome {
        cat.sightings.removeAll { $0.id == sighting.id }
        if cat.coverSightingID == sighting.id {
            cat.coverSightingID = nil
        }
        guard cat.sightings.isEmpty else { return .sightingRemoved }
        let catID = cat.id
        context.delete(cat)
        return .catRemoved(catID: catID)
    }

    private func saveOrRollBack() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
