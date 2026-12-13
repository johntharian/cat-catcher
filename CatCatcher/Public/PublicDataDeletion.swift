import Foundation
import SwiftData

/// "Delete my public data": removes everything this person has on the public map server, then
/// makes every local cat private again. Local cats and sightings are never deleted.
@MainActor
enum PublicDataDeletion {
    enum Failure: Error {
        /// The server delete worked but this phone couldn't save its own changes yet.
        /// The reset stays pending and `SyncEngine` finishes it on its next run.
        case localSaveFailed(any Error)
    }

    /// Set before the server delete and cleared once the local reset has saved. While it is set,
    /// `SyncEngine` finishes the local reset before doing anything else, even after a relaunch,
    /// so cats that were just deleted from the server are never uploaded again.
    private static let pendingResetKey = "pendingPublicDataReset"

    static var isResetPending: Bool {
        UserDefaults.standard.bool(forKey: pendingResetKey)
    }

    /// The sync engine is suspended for the whole delete so it can't re-upload a cat or write
    /// records halfway through. The server goes first, while the session and records still
    /// exist: if it fails, nothing on this phone changes and the engine carries on as before.
    /// Only after it succeeds are the cats made private, the records dropped and the profile
    /// forgotten. With no public cats left, the resumed engine creates no new session.
    ///
    /// Without a session (never shared or viewed) there's nothing on the server, so no session
    /// is created and only this phone's flags are cleared.
    static func run(in context: ModelContext, store: (any PublicStore)?) async throws {
        let engine = SyncEngine.shared
        await engine.suspend()
        defer { engine.resume() }
        UserDefaults.standard.set(true, forKey: pendingResetKey)
        do {
            try await store?.deleteMyData()
        } catch {
            UserDefaults.standard.removeObject(forKey: pendingResetKey)
            throw error
        }
        do {
            try resetLocally(in: context)
        } catch {
            // The flag stays set: the resumed engine retries the reset before any upload.
            throw Failure.localSaveFailed(error)
        }
    }

    /// Makes every cat private, drops every `Remote*Record`, forgets the profile flags and then
    /// clears the pending flag. Nothing else is touched. On a save failure the context is rolled
    /// back, the flag stays set, and the error is thrown.
    static func resetLocally(in context: ModelContext) throws {
        do {
            for cat in try context.fetch(FetchDescriptor<Cat>(predicate: #Predicate { $0.isPublic })) {
                cat.isPublic = false
            }
            for record in try context.fetch(FetchDescriptor<RemoteCatRecord>()) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<RemoteSightingRecord>()) {
                context.delete(record)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        PublicProfile.forgetLocally()
        UserDefaults.standard.removeObject(forKey: pendingResetKey)
    }
}
