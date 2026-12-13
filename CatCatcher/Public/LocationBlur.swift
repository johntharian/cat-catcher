import CoreLocation

/// Snaps a coordinate to the centre of a ~300 m grid cell so exact spots are never published.
enum LocationBlur {
    private static let latStep = 0.0027
    private static let minCosLat = 0.01  // keeps the longitude step finite near the poles

    static func blurred(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let row = (c.latitude / latStep).rounded(.down)
        let centreLat = (row + 0.5) * latStep
        let lonStep = latStep / max(cos(centreLat * .pi / 180), minCosLat)
        let col = (c.longitude / lonStep).rounded(.down)
        return CLLocationCoordinate2D(latitude: centreLat, longitude: (col + 0.5) * lonStep)
    }
}

/// The neighbourhood (else city) name for a blurred cell centre; nil when unknown or offline.
func publicAreaName(for blurred: CLLocationCoordinate2D) async -> String? {
    await PlaceNamer.areaName(for: CLLocation(latitude: blurred.latitude, longitude: blurred.longitude))
}
