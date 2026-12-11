import CoreLocation
import Foundation

/// One-shot location capture for the moment a photo is taken.
/// Never throws: denied, failed, cancelled or timed-out requests return nil.
@MainActor
final class LocationProvider: NSObject, ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus

    private let manager = CLLocationManager()
    /// Callers waiting for the in-flight fix, each with its own timeout.
    /// A waiter is removed before it is resumed, so each continuation resumes exactly once.
    private var waiters: [UUID: Waiter] = [:]

    private struct Waiter {
        let continuation: CheckedContinuation<CLLocation?, Never>
        var timeout: Task<Void, Never>?
    }

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// Asks for "when in use" permission if the user hasn't decided yet.
    func requestPermissionIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// The current location, or nil when denied, failed, cancelled or not found within `timeout`.
    /// Requests permission on first use. The timeout starts now, so callers that can wait for the
    /// prompt to be answered first (as the camera screen does) should, or a slow answer eats it.
    func currentLocation(timeout: Duration = .seconds(5)) async -> CLLocation? {
        requestPermissionIfNeeded()
        guard !Self.isDenied(authorization) else { return nil }

        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[id] = Waiter(continuation: continuation)
                waiters[id]?.timeout = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    self?.resolve(id, with: nil)
                }
                if Self.isAuthorized(authorization) {
                    manager.requestLocation()
                }
                // Otherwise the fix is requested once authorization arrives.
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, with: nil) }
        }
    }

    /// The location services last delivered (to any app), if it is no older than `maxAge` and
    /// accurate to within `maxAccuracy` metres. A cheap fallback when a fresh fix times out.
    func recentLocation(maxAge: TimeInterval, maxAccuracy: CLLocationAccuracy = 100) -> CLLocation? {
        guard Self.isAuthorized(authorization), let location = manager.location else { return nil }
        return location.isRecent(within: maxAge) && location.horizontalAccuracy >= 0
            && location.horizontalAccuracy <= maxAccuracy ? location : nil
    }

    private func resolve(_ id: UUID, with location: CLLocation?) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timeout?.cancel()
        waiter.continuation.resume(returning: location)
    }

    private func resolveAll(with location: CLLocation?) {
        for id in Array(waiters.keys) {
            resolve(id, with: location)
        }
    }

    private func authorizationChanged(to status: CLAuthorizationStatus) {
        authorization = status
        if Self.isDenied(status) {
            resolveAll(with: nil)
        } else if Self.isAuthorized(status), !waiters.isEmpty {
            manager.requestLocation()
        }
    }

    private static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    private static func isDenied(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }
}

extension LocationProvider: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in self?.authorizationChanged(to: status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor [weak self] in self?.resolveAll(with: location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in self?.resolveAll(with: nil) }
    }
}

extension CLLocation {
    /// True when this fix was taken no more than `maxAge` seconds ago.
    func isRecent(within maxAge: TimeInterval, now: Date = .now) -> Bool {
        now.timeIntervalSince(timestamp) <= maxAge
    }
}
