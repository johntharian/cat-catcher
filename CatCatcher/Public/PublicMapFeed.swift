import Foundation
import MapKit
import Observation

/// Other people's public sightings for the visible part of the map.
///
/// The map reports each settled region; the feed waits 0.5 s for the map to stop moving,
/// cancels any fetch still running, and fetches the area (a little beyond the edges so
/// small pans don't make pins pop). The server leaves out the caller's own cats, blocked
/// people and hidden cats; own cats always come from local data.
///
/// On failure the last pins stay and `unreachable` turns on (the map shows "Can't reach
/// the public map right now"). Network failures retry on a timer, backing off from 30 s
/// to 5 min; server refusals (e.g. sign-in turned off) don't, and wait for the next region
/// change or `resume()`. Nothing is fetched or retried while paused (map not on screen, or
/// the app not active), so the server is never polled in the background.
/// Fetching signs in anonymously if there is no session yet (invisible to the person).
@MainActor
@Observable
final class PublicMapFeed {
    /// Other people's pins, newest first.
    private(set) var pins: [MapPin] = []
    /// True after a failed fetch, until one succeeds.
    private(set) var unreachable = false

    @ObservationIgnored private let store: any PublicStore
    @ObservationIgnored private var lastRect: MKMapRect?
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// Owners blocked on this device; their pins are dropped at once, before the server agrees.
    @ObservationIgnored private var blockedOwners: Set<UUID> = []
    /// False while the map is off screen or the app isn't active.
    @ObservationIgnored private var isActive = false
    /// A fetch was asked for while paused; it runs on `resume()`.
    @ObservationIgnored private var fetchWhenResumed = false
    @ObservationIgnored private var retryDelay = PublicMapFeed.firstRetryDelay

    static let debounce: Duration = .milliseconds(500)
    static let firstRetryDelay: Duration = .seconds(30)
    static let maxRetryDelay: Duration = .seconds(300)

    init(store: any PublicStore) {
        self.store = store
    }

    /// The feed for this build, or nil when the public map is not configured (or in the
    /// unit-test host, which never talks to the server).
    static func make() -> PublicMapFeed? {
        guard !PublicBackend.isRunningTests else { return nil }
        return SupabasePublicStore.shared.map { PublicMapFeed(store: $0) }
    }

    /// The map settled on `rect`: fetch it after the debounce, replacing any pending fetch.
    func regionChanged(_ rect: MKMapRect) {
        lastRect = rect
        schedule(after: Self.debounce)
    }

    /// Fetches the last region again now (e.g. after blocking someone).
    func refresh() {
        schedule(after: .zero)
    }

    /// The map is on screen and the app active: fetch if anything is owed or the last fetch failed.
    func resume() {
        guard !isActive else { return }
        isActive = true
        if fetchWhenResumed || unreachable {
            schedule(after: .zero)
        }
    }

    /// The map left the screen or the app went inactive: stop fetching and retrying.
    func pause() {
        guard isActive else { return }
        isActive = false
        // A fetch cut short here runs again on resume.
        if fetchTask != nil { fetchWhenResumed = true }
        fetchTask?.cancel()
        fetchTask = nil
        retryTask?.cancel()
        retryTask = nil
    }

    /// Drops `ownerID`'s pins now and keeps them out of later results.
    func hideOwner(_ ownerID: UUID) {
        blockedOwners.insert(ownerID)
        pins.removeAll { $0.ownerID == ownerID }
    }

    /// Lets `ownerID`'s pins back in (after an unblock in Settings) and fetches again.
    func showOwner(_ ownerID: UUID) {
        guard blockedOwners.remove(ownerID) != nil else { return }
        refresh()
    }

    private func schedule(after delay: Duration) {
        guard let rect = lastRect else { return }
        guard isActive else {
            fetchWhenResumed = true
            return
        }
        fetchWhenResumed = false
        fetchTask?.cancel()
        retryTask?.cancel()
        retryTask = nil
        fetchTask = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            await self?.fetch(rect)
        }
    }

    private func fetch(_ rect: MKMapRect) async {
        do {
            let rows = try await store.fetchInRect(Self.geoRect(for: rect))
            guard !Task.isCancelled else { return }
            fetchTask = nil
            let fetched = rows.filter { !blockedOwners.contains($0.ownerID) }.map(MapPin.init(publicRow:))
            if fetched != pins { pins = fetched }
            if unreachable { unreachable = false }
            retryDelay = Self.firstRetryDelay
        } catch {
            guard !Task.isCancelled, !Self.isCancellation(error) else { return }
            fetchTask = nil
            if !unreachable { unreachable = true }
            // Only network failures are retried on a timer; a refusal would just be refused again.
            guard Self.isTransportError(error) else { return }
            let delay = retryDelay
            retryDelay = min(retryDelay * 2, Self.maxRetryDelay)
            retryTask = Task { [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                self?.retry()
            }
        }
    }

    /// The area to fetch: `rect` grown by a fifth on each side, as degrees, then snapped outward
    /// to a 0.01° grid so the request never carries an exact point.
    static func geoRect(for rect: MKMapRect) -> GeoRect {
        var padded = rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2)
        // Keep it within the poles; across the antimeridian GeoRect wraps the longitudes.
        let world = MKMapRect.world
        let minY = max(padded.minY, world.minY)
        let maxY = min(padded.maxY, world.maxY)
        padded = MKMapRect(x: padded.minX, y: minY, width: min(padded.width, world.width), height: maxY - minY)
        return GeoRect(region: MKCoordinateRegion(padded)).snappedOutward()
    }

    /// A timed retry: like `refresh()`, but keeps the back-off.
    private func retry() {
        retryTask = nil
        guard isActive, let rect = lastRect else { return }
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in await self?.fetch(rect) }
    }

    /// The request never got an answer (offline, timeout, DNS, TLS…).
    private static func isTransportError(_ error: any Error) -> Bool {
        error is URLError || (error as NSError).domain == NSURLErrorDomain
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
    }
}
