import CoreGraphics
import CoreLocation
import Foundation
import Observation

/// Drives the catch flow: photo → sticker → save as a new cat or a sighting of a known cat.
/// All saving goes through `CatRepository`.
@MainActor
@Observable
final class CatchFlowModel {
    enum Step: Equatable {
        case camera, processing, reveal, noSubject, assign, saved
    }

    enum AssignMode: Equatable {
        case newCat, seenBefore
    }

    private(set) var step: Step = .camera
    private(set) var sticker: CGImage?
    private(set) var isCutout = false
    private(set) var assignMode: AssignMode = .newCat
    /// True while a save is in progress (including the bounded wait for the place name).
    private(set) var isSaving = false
    /// The cat created or updated by the last save.
    private(set) var savedCat: Cat?
    /// Set by the share gate's Share button. Applied to the saved cat only after the local
    /// save succeeded; it can never make the save fail.
    var makePublic = false

    private let stickerMaker: StickerMaker
    private let repository: CatRepository
    private let placeName: @Sendable (CLLocation) async -> String?
    private let placeNameTimeout: Duration

    private var photo: CGImage?
    private var location: CLLocation?
    private var capturedAt = Date.now
    private var placeNameLookup: Task<String?, Never>?

    init(
        stickerMaker: StickerMaker,
        repository: CatRepository,
        placeName: @escaping @Sendable (CLLocation) async -> String?,
        placeNameTimeout: Duration = .seconds(5)
    ) {
        self.stickerMaker = stickerMaker
        self.repository = repository
        self.placeName = placeName
        self.placeNameTimeout = placeNameTimeout
    }

    /// `photo` must be orientation-normalized. Lifts the cat out of it; Vision failures
    /// count as "no subject". Starts the place-name lookup in the background.
    func photoTaken(_ photo: CGImage, at location: CLLocation?) async {
        self.photo = photo
        self.location = location
        capturedAt = .now
        sticker = nil
        isCutout = false
        // A share is confirmed for one photo; a new photo starts private.
        makePublic = false
        startPlaceNameLookup(for: location)
        step = .processing

        let result = try? await stickerMaker.makeSticker(from: photo)
        guard step == .processing, self.photo === photo else { return } // retaken or closed meanwhile
        if case .cutout(let cutout) = result {
            sticker = cutout
            isCutout = true
            step = .reveal
        } else {
            step = .noSubject
        }
    }

    /// Keeps the uncut photo (rounded and outlined) as the sticker.
    func useWholePhoto() {
        guard let photo else { return }
        sticker = wholePhotoSticker(from: photo)
        isCutout = false
        makePublic = false
        step = .reveal
    }

    func retake() {
        placeNameLookup?.cancel()
        placeNameLookup = nil
        photo = nil
        location = nil
        sticker = nil
        isCutout = false
        makePublic = false
        step = .camera
    }

    func chooseAssign(_ mode: AssignMode) {
        guard sticker != nil else { return }
        // Each mode confirms sharing its own way, so a choice made in one never carries over.
        if mode != assignMode { makePublic = false }
        assignMode = mode
        step = .assign
    }

    func backToReveal() {
        guard sticker != nil else { return }
        step = .reveal
    }

    /// Blank name or notes are stored as nil (the cat then shows as "Unnamed").
    func saveAsNewCat(name: String?, notes: String?) async throws {
        try await save { [repository] draft in
            try repository.createCat(name: name.trimmedOrNil, notes: notes.trimmedOrNil, firstSighting: draft)
        }
    }

    func saveAsSighting(of cat: Cat) async throws {
        try await save { [repository] draft in
            _ = try repository.addSighting(draft, to: cat)
            return cat
        }
    }

    /// Existing cats for "Seen before": nearest to this photo's location first,
    /// or most recently seen first without a location.
    func rankedCats() -> [Cat] {
        let cats = (try? repository.allCatsByRecentSighting()) ?? []
        return rankCatsForSeenBefore(cats, near: location)
    }

    /// The photo's exact coordinate, for the share preview (which only draws its blurred cell).
    var coordinate: CLLocationCoordinate2D? { location?.coordinate }

    // MARK: - Helpers

    private func save(_ write: (SightingDraft) throws -> Cat) async throws {
        guard let photo, let sticker, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        let draft = SightingDraft(
            photo: photo,
            sticker: sticker,
            isCutout: isCutout,
            capturedAt: capturedAt,
            latitude: location?.coordinate.latitude,
            longitude: location?.coordinate.longitude,
            placeName: await resolvedPlaceName()
        )
        let cat = try write(draft)
        if makePublic { makeCatPublic(cat) }
        savedCat = cat
        step = .saved
    }

    /// Best effort: if this extra save fails, the cat simply stays private.
    private func makeCatPublic(_ cat: Cat) {
        guard !cat.isPublic, let context = cat.modelContext else { return }
        cat.isPublic = true
        do {
            try context.save()
        } catch {
            cat.isPublic = false
            return
        }
        SyncEngine.shared.kick()
    }

    private func startPlaceNameLookup(for location: CLLocation?) {
        placeNameLookup?.cancel()
        placeNameLookup = location.map { location in
            Task { [placeName] in await placeName(location) }
        }
    }

    /// The looked-up place name, or nil if there is none or it takes longer than
    /// `placeNameTimeout` from now. Never blocks saving beyond that bound.
    private func resolvedPlaceName() async -> String? {
        guard let lookup = placeNameLookup else { return nil }
        let timeout = placeNameTimeout
        let name = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let once = ResumeOnce(continuation)
            Task { once.resume(with: await lookup.value) }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(with: nil)
            }
        }
        if name == nil { lookup.cancel() }
        return name
    }
}

/// Resumes a continuation with whichever result arrives first.
@MainActor
private final class ResumeOnce {
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func resume(with value: String?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

private extension Optional<String> {
    var trimmedOrNil: String? {
        guard let trimmed = self?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
