import CoreLocation
import Foundation
import Observation
import SwiftData

enum CatSyncStatus: Equatable, Sendable {
    case synced
    case pending
    case failed
}

/// Sends public cats to the public map server.
///
/// Each run plans with `SyncPlanner` (local public cats vs. `Remote*Record`s) and performs the
/// actions one at a time, updating the records after each success. Local data is only read,
/// never changed, so a network failure can never affect a cat. Does nothing when the public map
/// is not configured, and only signs in when there is something to send or delete.
@MainActor
@Observable
final class SyncEngine {
    static let shared = SyncEngine()

    /// Per local public cat. Cats that are not public have no entry.
    private(set) var status: [UUID: CatSyncStatus] = [:]
    /// False after a run failed to reach the server; true again after the next success.
    private(set) var isReachable = true
    /// Server user ids whose shared cats this phone lost the ability to change (the sign-in was
    /// lost and a new one made). Their cats stay on the public map until the app owner removes
    /// them. Kept until the person has seen the notice in Settings.
    private(set) var lostOwnerIDs: [UUID] = SyncEngine.loadLostOwnerIDs()

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var backend: PublicBackend?
    @ObservationIgnored private var store: (any PublicStore)?
    @ObservationIgnored private var images: ImageStore = .shared
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var rerunRequested = false
    @ObservationIgnored private var saveObserver: (any NSObjectProtocol)?
    /// The context the current run writes records through; its own saves don't trigger a kick.
    @ObservationIgnored private var runContextID: ObjectIdentifier?
    /// True between `suspend()` and `resume()`: no run starts, and kicks are ignored.
    @ObservationIgnored private var isSuspended = false

    private static let retryDelay: Duration = .seconds(60)
    private static let lostOwnersKey = "lostPublicOwnerIDs"

    private init() {}

    /// Connects to the app's container and kicks once. Safe to call more than once.
    func start(container: ModelContainer) {
        // The unit-test host never talks to the server.
        guard self.container == nil, !PublicBackend.isRunningTests, let backend = PublicBackend.shared else { return }
        self.container = container
        self.backend = backend
        self.store = SupabasePublicStore(backend: backend)
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: nil, queue: .main
        ) { note in
            let source = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard source == nil || source != SyncEngine.shared.runContextID else { return }
                SyncEngine.shared.kick()
            }
        }
        kick()
    }

    /// Schedules a sync in 1 s (restarting the wait on each call). Never throws.
    func kick() {
        guard store != nil, !isSuspended else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.runOrQueue()
        }
    }

    /// One run at a time; a kick during a run causes exactly one more run afterwards.
    private func runOrQueue() {
        guard !isSuspended else { return }
        if runTask != nil {
            rerunRequested = true
            return
        }
        runTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                rerunRequested = false
                await runOnce()
            } while rerunRequested && !isSuspended
            runTask = nil
        }
    }

    /// Not re-entrant: one caller at a time (only "Delete my public data" uses it).
    /// Stops syncing until `resume()`, e.g. while "Delete my public data" runs, so no run can
    /// re-upload a cat or write records mid-delete. Cancels any pending kick and retry, cancels
    /// the run in progress and returns once it has ended.
    func suspend() async {
        isSuspended = true
        debounceTask?.cancel()
        debounceTask = nil
        retryTask?.cancel()
        retryTask = nil
        rerunRequested = false
        if let runTask {
            runTask.cancel()
            await runTask.value
        }
    }

    /// Ends `suspend()` and syncs again (after the usual debounce).
    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        kick()
    }

    private func runOnce() async {
        guard let container, let backend, let store else { return }
        retryTask?.cancel()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        runContextID = ObjectIdentifier(context)
        defer { runContextID = nil }

        // A "Delete my public data" whose local part didn't save (possibly before a relaunch):
        // finish it before anything else. Until it saves, nothing is sent and no session is made.
        if PublicDataDeletion.isResetPending {
            do {
                try PublicDataDeletion.resetLocally(in: context)
            } catch {
                return
            }
        }

        let local: [LocalPublicCat]
        var remoteCats: [RemoteCatSnapshot]
        var remoteSightings: [RemoteSightingSnapshot]
        do {
            local = try Self.localPublicCats(in: context)
            remoteCats = try context.fetch(FetchDescriptor<RemoteCatRecord>()).map {
                RemoteCatSnapshot(catID: $0.catID, ownerID: $0.ownerID, name: $0.name, coverSightingID: $0.coverSightingID)
            }
            remoteSightings = try context.fetch(FetchDescriptor<RemoteSightingRecord>()).map {
                RemoteSightingSnapshot(sightingID: $0.sightingID, catID: $0.catID, ownerID: $0.ownerID)
            }
        } catch {
            return
        }
        if let owner = backend.currentUserID {
            dropLostSessionRecords(owner: owner, cats: &remoteCats, sightings: &remoteSightings, in: context)
        }

        // Nothing public and nothing on the server: never create a session for this. Records
        // without a session belong to a lost session, which a new one couldn't delete anyway.
        let hasRecords = !remoteCats.isEmpty || !remoteSightings.isEmpty
        guard !local.isEmpty || (hasRecords && backend.currentUserID != nil) else {
            publish(local: [], pending: [], failed: [])
            return
        }

        var plan: [SyncAction] = []
        if let owner = backend.currentUserID {
            plan = SyncPlanner.plan(local: local, remoteCats: remoteCats, remoteSightings: remoteSightings, ownerID: owner)
            if plan.isEmpty {
                // Nothing left to send, so there is no outstanding "can't reach" to show.
                isReachable = true
                publish(local: local, pending: [], failed: [])
                return
            }
        }

        let owner: UUID
        do {
            owner = try await backend.ensureSession()
        } catch {
            let offline = Self.isTransportError(error)
            isReachable = !offline
            // Without a session nothing could be checked, so every cat that may need sending failed.
            let unsent = plan.isEmpty ? Set(local.map(\.id)) : Set(plan.map(\.catID))
            publish(local: local, pending: [], failed: unsent)
            if offline { scheduleRetry() }
            return
        }
        isReachable = true
        // A new session (the old one was lost): its records can't be acted on any more.
        dropLostSessionRecords(owner: owner, cats: &remoteCats, sightings: &remoteSightings, in: context)
        plan = SyncPlanner.plan(local: local, remoteCats: remoteCats, remoteSightings: remoteSightings, ownerID: owner)
        publish(local: local, pending: Set(plan.map(\.catID)), failed: [])
        await saveProfileIfNeeded(owner: owner, plan: plan, store: store)

        var failed: Set<UUID> = []
        var hadTransportFailure = false
        var unfinished: Set<UUID> = []
        for (index, action) in plan.enumerated() {
            // Suspended mid-run (cancelled), or something changed (e.g. sharing turned off):
            // stop before the next server call. Records are saved per action, so the rerun
            // that follows plans from here with the latest local data.
            if Task.isCancelled || rerunRequested {
                unfinished = Set(plan[index...].map(\.catID))
                break
            }
            // A sighting can't go up under a cat that failed to go up.
            if case .uploadSighting = action, failed.contains(action.catID) { continue }
            do {
                try await perform(action, store: store)
                record(action, owner: owner, in: context)
                isReachable = true
            } catch {
                failed.insert(action.catID)
                if Self.isTransportError(error) {
                    hadTransportFailure = true
                    isReachable = false
                } else {
                    // The server answered (with a rejection), so it is reachable.
                    isReachable = true
                }
            }
        }
        publish(local: local, pending: unfinished.subtracting(failed), failed: failed)
        // Only network failures retry on a timer. Server rejections (e.g. no profile yet, RLS) and
        // local file errors wait for the next kick: a local change or the app coming forward.
        if hadTransportFailure { scheduleRetry() }
    }

    /// True when the server could not be reached at all (offline, timeout, DNS, TLS...),
    /// as opposed to the server answering with an error.
    private static func isTransportError(_ error: any Error) -> Bool {
        if error is URLError { return true }
        return (error as NSError).domain == NSURLErrorDomain
    }

    private func perform(_ action: SyncAction, store: any PublicStore) async throws {
        switch action {
        case .upsertCat(let cat):
            try await store.upsertCat(cat)
        case .uploadSighting(let sighting):
            let photoURL = images.fileURL(named: sighting.photoFilename)
            let stickerURL = images.fileURL(named: sighting.stickerFilename)
            let (photo, sticker) = try await Task.detached(priority: .utility) {
                (try UploadImages.photoJPEG(from: photoURL), try UploadImages.stickerPNG(from: stickerURL))
            }.value
            // Only the blurred cell centre ever leaves the phone.
            let blurred = sighting.coordinate.map(LocationBlur.blurred)
            let area: String? = if let blurred { await publicAreaName(for: blurred) } else { nil }
            try await store.uploadSighting(sighting, blurred: blurred, areaName: area, photo: photo, sticker: sticker)
        case .deleteSighting(let id, let catID):
            try await store.deleteSighting(id: id, catID: catID)
        case .deleteCat(let id):
            try await store.deleteCat(id: id)
        }
    }

    /// Updates the server records after `action` succeeded, and saves.
    private func record(_ action: SyncAction, owner: UUID, in context: ModelContext) {
        switch action {
        case .upsertCat(let cat):
            if let existing = try? context.fetch(Self.catRecord(cat.id)).first {
                existing.ownerID = owner
                existing.name = cat.name
                existing.coverSightingID = cat.coverSightingID
            } else {
                context.insert(RemoteCatRecord(catID: cat.id, ownerID: owner, name: cat.name, coverSightingID: cat.coverSightingID))
            }
        case .uploadSighting(let sighting):
            if let existing = try? context.fetch(Self.sightingRecord(sighting.id)).first {
                existing.catID = sighting.catID
                existing.ownerID = owner
            } else {
                context.insert(RemoteSightingRecord(sightingID: sighting.id, catID: sighting.catID, ownerID: owner))
            }
        case .deleteSighting(let id, let catID):
            // If it was just re-uploaded under another cat, the record now says so: keep it.
            for record in (try? context.fetch(Self.sightingRecord(id))) ?? [] where record.catID == catID {
                context.delete(record)
            }
        case .deleteCat(let id):
            for record in (try? context.fetch(Self.catRecord(id))) ?? [] {
                context.delete(record)
            }
            let sightings = FetchDescriptor<RemoteSightingRecord>(predicate: #Predicate { $0.catID == id })
            for record in (try? context.fetch(sightings)) ?? [] {
                context.delete(record)
            }
        }
        try? context.save()
    }

    /// Records owned by another user than `owner` mean the stored sign-in was lost (e.g. its
    /// refresh token was rejected) and a new anonymous user made: the old user's cats stay on the
    /// server, and this phone can no longer change them. Remembers those users for a one-time
    /// notice, forgets that the profile was saved (the new user has none yet), and drops the
    /// records so syncing goes on under the new user.
    private func dropLostSessionRecords(
        owner: UUID, cats: inout [RemoteCatSnapshot], sightings: inout [RemoteSightingSnapshot], in context: ModelContext
    ) {
        let lost = SyncPlanner.otherOwners(remoteCats: cats, remoteSightings: sightings, ownerID: owner)
        guard !lost.isEmpty else { return }
        let known = Set(lostOwnerIDs)
        let added = lost.subtracting(known).sorted { $0.uuidString < $1.uuidString }
        if !added.isEmpty {
            lostOwnerIDs += added
            UserDefaults.standard.set(lostOwnerIDs.map(\.uuidString), forKey: Self.lostOwnersKey)
        }
        PublicProfile.forgetSavedSession()
        removeRecords(notOwnedBy: owner, in: context)
        cats.removeAll { $0.ownerID != owner }
        sightings.removeAll { $0.ownerID != owner }
    }

    /// The person has read the lost-session notice.
    func dismissLostSessionNotice() {
        lostOwnerIDs = []
        UserDefaults.standard.removeObject(forKey: Self.lostOwnersKey)
    }

    private static func loadLostOwnerIDs() -> [UUID] {
        (UserDefaults.standard.stringArray(forKey: lostOwnersKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    /// The server refuses cats without a profile. After a new session (the old one lost) there is
    /// none, so the stored display name is saved again before anything is uploaded. If someone
    /// else holds that name now (usually the lost user), the name is forgotten so the person picks
    /// a new one in Settings; until then uploads fail and retry.
    private func saveProfileIfNeeded(owner: UUID, plan: [SyncAction], store: any PublicStore) async {
        let uploads = plan.contains {
            switch $0 {
            case .upsertCat, .uploadSighting: true
            case .deleteSighting, .deleteCat: false
            }
        }
        guard uploads, !PublicProfile.isSaved(for: owner), let name = PublicProfile.storedDisplayName else { return }
        do {
            let savedFor = try await store.upsertProfile(displayName: name)
            PublicProfile.markSaved(for: savedFor)
        } catch PublicStoreError.displayNameTaken {
            PublicProfile.forgetDisplayName()
        } catch {
            // Unreachable or refused: the uploads below fail and retry as usual.
        }
    }

    private func removeRecords(notOwnedBy owner: UUID, in context: ModelContext) {
        let cats = FetchDescriptor<RemoteCatRecord>(predicate: #Predicate { $0.ownerID != owner })
        let sightings = FetchDescriptor<RemoteSightingRecord>(predicate: #Predicate { $0.ownerID != owner })
        let stale: [any PersistentModel] = ((try? context.fetch(cats)) ?? []) + ((try? context.fetch(sightings)) ?? [])
        guard !stale.isEmpty else { return }
        stale.forEach { context.delete($0) }
        try? context.save()
    }

    private func publish(local: [LocalPublicCat], pending: Set<UUID>, failed: Set<UUID>) {
        var next: [UUID: CatSyncStatus] = [:]
        for cat in local {
            next[cat.id] = failed.contains(cat.id) ? .failed : pending.contains(cat.id) ? .pending : .synced
        }
        if next != status { status = next }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        guard !isSuspended else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            guard !Task.isCancelled else { return }
            self?.kick()
        }
    }

    // MARK: - Reading local data

    private static func localPublicCats(in context: ModelContext) throws -> [LocalPublicCat] {
        let cats = try context.fetch(FetchDescriptor<Cat>(predicate: #Predicate { $0.isPublic }))
        return cats.map { cat in
            LocalPublicCat(
                id: cat.id,
                name: cat.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                coverSightingID: cat.coverSighting?.id,
                sightings: cat.sightings
                    .sorted { $0.capturedAt < $1.capturedAt }
                    .map {
                        LocalPublicSighting(
                            id: $0.id, catID: cat.id, capturedAt: $0.capturedAt, coordinate: $0.coordinate,
                            photoFilename: $0.photoFilename, stickerFilename: $0.stickerFilename
                        )
                    }
            )
        }
    }

    private static func catRecord(_ id: UUID) -> FetchDescriptor<RemoteCatRecord> {
        FetchDescriptor(predicate: #Predicate { $0.catID == id })
    }

    private static func sightingRecord(_ id: UUID) -> FetchDescriptor<RemoteSightingRecord> {
        FetchDescriptor(predicate: #Predicate { $0.sightingID == id })
    }
}
