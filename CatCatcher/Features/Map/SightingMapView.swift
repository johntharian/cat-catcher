import CoreLocation
import MapKit
import SwiftUI

/// An `MKMapView` showing each pin as its sighting's sticker, clustering nearby
/// pins into a count badge. Fits all pins on first load (or whenever `fitID`
/// changes); with no pins it centres on the user's location when interactive
/// and location is authorized. Pins are diffed by id, so the map stays live as
/// sightings are added, moved or deleted.
struct SightingMapView: UIViewRepresentable {
    let pins: [MapPin]
    let onSelect: (UUID) -> Void
    let interactive: Bool
    /// Changing this refits the map to the current pins (e.g. when a filter changes).
    let fitID: AnyHashable?

    @Environment(\.displayScale) private var displayScale

    init(
        pins: [MapPin],
        onSelect: @escaping (UUID) -> Void,
        interactive: Bool = true,
        fitID: AnyHashable? = nil
    ) {
        self.pins = pins
        self.onSelect = onSelect
        self.interactive = interactive
        self.fitID = fitID
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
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
        coordinator.displayScale = displayScale
        let addedPins = coordinator.sync(pins, on: mapView)

        // Refit for a changed filter, and for pins caught while the map was offscreen
        // (e.g. on another tab), so new catches are in view when the map is next shown.
        let needsFit = !coordinator.hasFitted
            || fitID != coordinator.lastFitID
            || (addedPins && mapView.window == nil)
        if needsFit, let rect = Coordinator.fittingRect(for: pins.map(\.coordinate)) {
            mapView.fit(rect, animated: coordinator.hasFitted)
            coordinator.hasFitted = true
            coordinator.lastFitID = fitID
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, CLLocationManagerDelegate {
        var onSelect: (UUID) -> Void
        var displayScale: CGFloat = 3
        var hasFitted = false
        var lastFitID: AnyHashable?
        private var centredOnUser = false
        /// The annotations on the map, by sighting id.
        private var annotations: [UUID: SightingAnnotation] = [:]

        private var locationManager: CLLocationManager?
        private weak var mapView: MKMapView?

        init(onSelect: @escaping (UUID) -> Void) {
            self.onSelect = onSelect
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
        /// Returns whether any pin was added.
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
                if pin.stickerFilename != annotation.stickerFilename {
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
            return !added.isEmpty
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
                (view as? StickerAnnotationView)?.showSticker(
                    sighting.stickerFilename, displayScale: displayScale
                )
                return view
            }
            if annotation is MKClusterAnnotation {
                return mapView.dequeueReusableAnnotationView(
                    withIdentifier: StickerClusterView.reuseIdentifier, for: annotation
                )
            }
            return nil // The user's location keeps its standard blue dot.
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let sighting = view.annotation as? SightingAnnotation {
                mapView.deselectAnnotation(sighting, animated: false)
                onSelect(sighting.id)
            } else if let cluster = view.annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                // Zoom in close enough for the members to separate.
                let coordinates = cluster.memberAnnotations.map(\.coordinate)
                if let rect = Self.fittingRect(for: coordinates, minimumMeters: 120) {
                    mapView.setVisibleMapRect(rect, edgePadding: FittingMapView.padding, animated: true)
                }
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            // With nothing to show yet, start where the user is.
            guard !hasFitted, !centredOnUser, annotations.isEmpty, let location = userLocation.location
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
