import CoreLocation
import MapKit
import SwiftUI

/// A map showing each pin as its sighting's sticker, grouping nearby pins
/// into a fanned stack of their stickers with a count badge. Stickers and
/// groups shrink as the map zooms out. Fits all pins on first load (or whenever `fitID`
/// changes); with no pins it centres on the user's location when interactive
/// and location is authorized. Pins are diffed by id, so the map stays live as
/// sightings are added, moved or deleted. Tapping a cluster zooms in when that
/// splits it; otherwise it lists the cluster's sightings to choose from.
///
/// Other people's pins (`MapPin.isOthers`) are drawn with a white ring and group with
/// your own. Fitting and centring only ever look at your own pins, so the public layer
/// arriving never moves the map.
struct SightingMapView: View {
    let pins: [MapPin]
    let onSelect: (MapPin) -> Void
    let interactive: Bool
    /// Changing this refits the map to the current pins (e.g. when a filter changes).
    let fitID: AnyHashable?
    /// Called with the visible rect when the map settles after moving or zooming.
    let onRegionChange: ((MKMapRect) -> Void)?

    @State private var choice: ClusterChoice?
    /// Picked in the chooser; opened once the sheet has gone, so a push isn't lost mid-dismissal.
    @State private var pendingSelection: MapPin?

    init(
        pins: [MapPin],
        onSelect: @escaping (MapPin) -> Void,
        interactive: Bool = true,
        fitID: AnyHashable? = nil,
        onRegionChange: ((MKMapRect) -> Void)? = nil
    ) {
        self.pins = pins
        self.onSelect = onSelect
        self.interactive = interactive
        self.fitID = fitID
        self.onRegionChange = onRegionChange
    }

    var body: some View {
        StickerMapRepresentable(
            pins: pins,
            onSelect: onSelect,
            onChooseFromCluster: { choice = ClusterChoice(pins: $0) },
            onRegionChange: onRegionChange,
            interactive: interactive,
            fitID: fitID
        )
        .sheet(item: $choice, onDismiss: openPendingSelection) { choice in
            ClusterChooserSheet(pins: choice.pins) { pin in
                pendingSelection = pin
                self.choice = nil
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func openPendingSelection() {
        guard let pin = pendingSelection else { return }
        pendingSelection = nil
        onSelect(pin)
    }
}

/// The sightings in a tapped cluster that can't be split by zooming.
struct ClusterChoice: Identifiable {
    let id = UUID()
    let pins: [MapPin]
}

private struct StickerMapRepresentable: UIViewRepresentable {
    let pins: [MapPin]
    let onSelect: (MapPin) -> Void
    let onChooseFromCluster: ([MapPin]) -> Void
    let onRegionChange: ((MKMapRect) -> Void)?
    let interactive: Bool
    let fitID: AnyHashable?

    @Environment(\.displayScale) private var displayScale

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect, onChooseFromCluster: onChooseFromCluster, interactive: interactive)
    }

    func makeUIView(context: Context) -> FittingMapView {
        let mapView = FittingMapView()
        mapView.delegate = context.coordinator
        mapView.register(
            StickerAnnotationView.self,
            forAnnotationViewWithReuseIdentifier: StickerAnnotationView.reuseIdentifier
        )
        mapView.register(
            StickerClusterView.self,
            forAnnotationViewWithReuseIdentifier: StickerClusterView.reuseIdentifier
        )
        mapView.pointOfInterestFilter = .excludingAll
        mapView.isPitchEnabled = false
        if !interactive {
            mapView.isScrollEnabled = false
            mapView.isZoomEnabled = false
            mapView.isRotateEnabled = false
        }
        if interactive {
            context.coordinator.watchAuthorization(for: mapView)
        }
        return mapView
    }

    func updateUIView(_ mapView: FittingMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelect = onSelect
        coordinator.onChooseFromCluster = onChooseFromCluster
        coordinator.onRegionChange = onRegionChange
        coordinator.displayScale = displayScale
        let addedOwnPins = coordinator.sync(pins, on: mapView)

        // Refit for a changed filter, and for pins caught while the map was offscreen
        // (e.g. on another tab), so new catches are in view when the map is next shown.
        // Only your own pins count: other people's follow the map, not the other way round.
        let needsFit = !coordinator.hasFitted
            || fitID != coordinator.lastFitID
            || (addedOwnPins && mapView.window == nil)
        let ownCoordinates = pins.filter { !$0.isOthers }.map(\.coordinate)
        if needsFit, let rect = Coordinator.fittingRect(for: ownCoordinates) {
            mapView.fit(rect, animated: coordinator.hasFitted)
            coordinator.hasFitted = true
            coordinator.lastFitID = fitID
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, CLLocationManagerDelegate {
        var onSelect: (MapPin) -> Void
        var onChooseFromCluster: ([MapPin]) -> Void
        var onRegionChange: ((MKMapRect) -> Void)?
        let interactive: Bool
        var displayScale: CGFloat = 3
        var hasFitted = false
        var lastFitID: AnyHashable?
        private var centredOnUser = false
        /// The sticker size factor last applied to the annotation views (see `StickerZoom`).
        private var zoomFactor: CGFloat = 1
        /// Every sticker and group view handed to the map (on screen or queued for reuse),
        /// so a zoom can resize them all, not only the ones in view.
        private let zoomableViews = NSHashTable<MKAnnotationView>.weakObjects()
        /// The annotations on the map, by sighting id.
        private var annotations: [UUID: SightingAnnotation] = [:]

        private var locationManager: CLLocationManager?
        private weak var mapView: MKMapView?

        init(
            onSelect: @escaping (MapPin) -> Void,
            onChooseFromCluster: @escaping ([MapPin]) -> Void,
            interactive: Bool
        ) {
            self.onSelect = onSelect
            self.onChooseFromCluster = onChooseFromCluster
            self.interactive = interactive
        }

        /// Shows the user's location while (and whenever) it's authorized; never prompts.
        func watchAuthorization(for mapView: MKMapView) {
            self.mapView = mapView
            let manager = CLLocationManager()
            manager.delegate = self // Reports the current status now, and later changes.
            locationManager = manager
        }

        nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            let status = manager.authorizationStatus
            let authorized = status == .authorizedWhenInUse || status == .authorizedAlways
            // The manager was created on the main thread, so it calls back there.
            MainActor.assumeIsolated {
                mapView?.showsUserLocation = authorized
            }
        }

        /// Adds, moves and removes annotations so the map matches `pins`.
        /// Returns whether any of your own pins was added.
        @discardableResult
        func sync(_ pins: [MapPin], on mapView: MKMapView) -> Bool {
            let wanted = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var removed: [SightingAnnotation] = []
            var added: [SightingAnnotation] = []

            for (id, annotation) in annotations {
                guard let pin = wanted[id] else {
                    removed.append(annotation)
                    continue
                }
                // Anything but a move (sticker, cat, date, or public details) re-adds the pin.
                if pin.moved(to: annotation.coordinate) != annotation.pin {
                    removed.append(annotation)
                } else if pin.coordinate.latitude != annotation.coordinate.latitude
                    || pin.coordinate.longitude != annotation.coordinate.longitude {
                    annotation.coordinate = pin.coordinate
                }
            }
            for annotation in removed {
                annotations[annotation.id] = nil
            }
            for pin in pins where annotations[pin.id] == nil {
                let annotation = SightingAnnotation(pin: pin)
                annotations[pin.id] = annotation
                added.append(annotation)
            }
            if !removed.isEmpty { mapView.removeAnnotations(removed) }
            if !added.isEmpty { mapView.addAnnotations(added) }
            return added.contains { !$0.isOthers }
        }

        /// The map rect covering `coordinates`, at least `minimumMeters` across; nil when there are none.
        static func fittingRect(
            for coordinates: [CLLocationCoordinate2D], minimumMeters: Double = 600
        ) -> MKMapRect? {
            guard !coordinates.isEmpty else { return nil }
            var rect = MKMapRect.null
            for coordinate in coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            let minimumSide = minimumMeters * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
            if rect.width < minimumSide || rect.height < minimumSide {
                let width = max(rect.width, minimumSide)
                let height = max(rect.height, minimumSide)
                rect = MKMapRect(
                    x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height
                )
            }
            return rect
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if let sighting = annotation as? SightingAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: StickerAnnotationView.reuseIdentifier, for: sighting
                )
                if let sticker = view as? StickerAnnotationView {
                    zoomableViews.add(sticker)
                    sticker.setZoomFactor(currentZoomFactor(of: mapView))
                    sticker.showSticker(sighting.sticker, displayScale: displayScale)
                }
                return view
            }
            if annotation is MKClusterAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: StickerClusterView.reuseIdentifier, for: annotation
                )
                if let group = view as? StickerClusterView {
                    zoomableViews.add(group)
                    group.displayScale = displayScale
                    group.setZoomFactor(currentZoomFactor(of: mapView))
                    group.showMembers()
                }
                return view
            }
            return nil // The user's location keeps its standard blue dot.
        }

        /// The zoom factor for the map's current span.
        private func currentZoomFactor(of mapView: MKMapView) -> CGFloat {
            StickerZoom.factor(forLatitudeDelta: mapView.region.span.latitudeDelta)
        }

        /// Resizes every sticker and group view once the zoom factor has changed noticeably.
        /// Cheap enough to run on every frame of a pinch: usually it returns at the guard.
        private func applyZoom(to mapView: MKMapView) {
            let factor = currentZoomFactor(of: mapView)
            guard abs(factor - zoomFactor) >= 0.01 else { return }
            zoomFactor = factor
            for view in zoomableViews.allObjects {
                switch view {
                case let sticker as StickerAnnotationView: sticker.setZoomFactor(factor)
                case let group as StickerClusterView: group.setZoomFactor(factor)
                default: break
                }
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            applyZoom(to: mapView)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            applyZoom(to: mapView)
            onRegionChange?(mapView.visibleMapRect)
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let sighting = view.annotation as? SightingAnnotation {
                mapView.deselectAnnotation(sighting, animated: false)
                onSelect(sighting.pin)
            } else if let cluster = view.annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                let members = cluster.memberAnnotations.compactMap { $0 as? SightingAnnotation }
                if let rect = zoomTarget(for: members, in: mapView) {
                    mapView.setVisibleMapRect(rect, edgePadding: FittingMapView.padding, animated: true)
                } else {
                    onChooseFromCluster(members.map(\.pin))
                }
            }
        }

        /// Where to zoom so a tapped cluster splits, or nil when zooming can't help:
        /// the map is a fixed mini map, the members are too close to ever separate,
        /// or the target is no closer than the current view (never zoom out).
        private func zoomTarget(for members: [SightingAnnotation], in mapView: MKMapView) -> MKMapRect? {
            guard interactive, members.count > 1 else { return nil }
            let coordinates = members.map(\.coordinate)
            guard Self.spreadInMeters(coordinates) > Self.inseparableSpreadMeters,
                  let target = Self.fittingRect(for: coordinates, minimumMeters: 120)
            else { return nil }
            let visible = mapView.visibleMapRect
            let scale = max(target.width / visible.width, target.height / visible.height)
            return scale < 0.6 ? target : nil
        }

        /// Below this spread, 56 pt stickers overlap even at MapKit's closest zoom.
        private static let inseparableSpreadMeters: Double = 20

        /// The larger side of the members' bounding box, in meters.
        static func spreadInMeters(_ coordinates: [CLLocationCoordinate2D]) -> Double {
            guard let first = coordinates.first else { return 0 }
            var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 0, height: 0))
            for coordinate in coordinates.dropFirst() {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            let pointsPerMeter = MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
            return max(rect.width, rect.height) / pointsPerMeter
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            // With nothing to show yet, start where the user is.
            guard !hasFitted, !centredOnUser, !annotations.values.contains(where: { !$0.isOthers }),
                  let location = userLocation.location
            else { return }
            centredOnUser = true
            mapView.setRegion(
                MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500),
                animated: false
            )
        }
    }
}

/// An `MKMapView` that defers a fit until it has a size, so fitting from the
/// first `updateUIView` (before layout) still frames the pins correctly.
final class FittingMapView: MKMapView {
    static let padding = UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40)
    private var pendingFit: MKMapRect?

    func fit(_ rect: MKMapRect, animated: Bool) {
        if bounds.width > Self.padding.left + Self.padding.right,
           bounds.height > Self.padding.top + Self.padding.bottom {
            setVisibleMapRect(rect, edgePadding: Self.padding, animated: animated)
        } else {
            pendingFit = rect
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let rect = pendingFit,
           bounds.width > Self.padding.left + Self.padding.right,
           bounds.height > Self.padding.top + Self.padding.bottom {
            pendingFit = nil
            setVisibleMapRect(rect, edgePadding: Self.padding, animated: false)
        }
    }
}
