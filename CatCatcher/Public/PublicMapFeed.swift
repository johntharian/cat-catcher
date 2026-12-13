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
/// the public map right now"); the feed then retries every 30 s until a fetch works.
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

    static let debounce: Duration = .milliseconds(500)
    static let retryInterval: Duration = .seconds(30)

    init(store: any PublicStore) {
        self.store = store
    }

    /// The feed for this build, or nil when the public map is not configured.
    static func make() -> PublicMapFeed? {
        SupabasePublicStore.shared.map { PublicMapFeed(store: $0) }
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

    /// Drops `ownerID`'s pins now and keeps them out of later results.
    func hideOwner(_ ownerID: UUID) {
        blockedOwners.insert(ownerID)
        pins.removeAll { $0.ownerID == ownerID }
    }

    private func schedule(after delay: Duration) {
        guard let rect = lastRect else { return }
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
            pins = rows.filter { !blockedOwners.contains($0.ownerID) }.map(MapPin.init(publicRow:))
            unreachable = false
        } catch {
            guard !Task.isCancelled, !Self.isCancellation(error) else { return }
            unreachable = true
            retryTask = Task { [weak self] in
                do { try await Task.sleep(for: Self.retryInterval) } catch { return }
                self?.refresh()
            }
        }
    }

    /// The area to fetch: `rect` grown by a fifth on each side, as degrees.
    static func geoRect(for rect: MKMapRect) -> GeoRect {
        var padded = rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2)
        // Keep it within the poles; across the antimeridian GeoRect wraps the longitudes.
        let world = MKMapRect.world
        let minY = max(padded.minY, world.minY)
        let maxY = min(padded.maxY, world.maxY)
        padded = MKMapRect(x: padded.minX, y: minY, width: min(padded.width, world.width), height: maxY - minY)
        return GeoRect(region: MKCoordinateRegion(padded))
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return (error as NSError).domain == NSURLErrorDomain && (error as NSError).code == NSURLErrorCancelled
    }
}
