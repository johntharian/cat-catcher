import CoreLocation
import MapKit

/// Turns a coordinate into a short human place name via Apple reverse geocoding.
/// Failures (offline, throttled, nothing found) yield nil and are otherwise ignored.
enum PlaceNamer {
    /// "street, locality", or the locality alone, or nil when the locality is unknown.
    static func placeName(for location: CLLocation) async -> String? {
        if #available(iOS 26, *) {
            return await mapKitPlaceName(for: location)
        } else {
            return await geocoderPlaceName(for: location)
        }
    }

    /// "street, locality", or the locality alone (no street, or the street repeats it), or nil without a locality.
    static func format(street: String?, locality: String?) -> String? {
        let street = street?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let locality = locality?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch (street, locality) {
        case let (street?, locality?) where street != locality: return "\(street), \(locality)"
        case let (_, locality?): return locality
        case (_, nil): return nil
        }
    }

    /// The neighbourhood (`subLocality`), else the locality, or nil. Shares `placeName`'s failure handling.
    static func areaName(for location: CLLocation) async -> String? {
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else {
            return nil
        }
        return (placemark.subLocality?.nilIfEmpty ?? placemark.locality?.nilIfEmpty)
    }

    @available(iOS 26, *)
    private static func mapKitPlaceName(for location: CLLocation) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first
        else { return nil }
        // For reverse-geocoded items, `name` is the street-level address line.
        return format(street: item.name, locality: item.addressRepresentations?.cityName)
    }

    private static func geocoderPlaceName(for location: CLLocation) async -> String? {
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else {
            return nil
        }
        return format(street: placemark.thoroughfare, locality: placemark.locality)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
