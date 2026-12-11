import CoreLocation
import Foundation

/// Orders cats for the "Seen before" picker.
///
/// With a location: nearest first, by the closest of each cat's located sightings;
/// cats with no located sightings follow, most recently seen first.
/// Without a location: most recently seen first.
func rankCatsForSeenBefore(_ cats: [Cat], near location: CLLocation?) -> [Cat] {
    let byRecency: (Cat, Cat) -> Bool = { lhs, rhs in
        (lhs.lastSeen ?? .distantPast) > (rhs.lastSeen ?? .distantPast)
    }
    guard let location else { return cats.sorted(by: byRecency) }

    let ranked = cats.map { cat in
        (cat: cat, distance: closestDistance(of: cat, to: location))
    }
    return ranked.sorted { lhs, rhs in
        switch (lhs.distance, rhs.distance) {
        case let (l?, r?) where l != r: return l < r
        case (_?, nil): return true
        case (nil, _?): return false
        default: return byRecency(lhs.cat, rhs.cat)
        }
    }.map(\.cat)
}

private func closestDistance(of cat: Cat, to location: CLLocation) -> CLLocationDistance? {
    cat.sightings
        .compactMap(\.coordinate)
        .map { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: location) }
        .min()
}
