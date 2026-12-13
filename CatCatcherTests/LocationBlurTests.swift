import CoreLocation
import Testing
@testable import CatCatcher

struct LocationBlurTests {
    @Test func sameCellSameSpot() {
        let a = LocationBlur.blurred(CLLocationCoordinate2D(latitude: 12.97160, longitude: 77.59460))
        let b = LocationBlur.blurred(CLLocationCoordinate2D(latitude: 12.97170, longitude: 77.59470))
        #expect(a.latitude == b.latitude)
        #expect(a.longitude == b.longitude)
    }

    @Test func withinCell() {
        let samples = [
            (12.9716, 77.5946), (60.1699, 24.9384), (-33.8688, 151.2093),
            (40.7128, -74.0060), (-0.1807, -78.4678),
        ]
        for (lat, lon) in samples {
            let input = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            let output = LocationBlur.blurred(input)
            let metres = CLLocation(latitude: lat, longitude: lon)
                .distance(from: CLLocation(latitude: output.latitude, longitude: output.longitude))
            #expect(metres < 300)
        }
    }

    @Test func deterministic() {
        let once = LocationBlur.blurred(CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093))
        let twice = LocationBlur.blurred(once)
        #expect(once.latitude == twice.latitude)
        #expect(once.longitude == twice.longitude)
    }

    @Test func fetchRectSnapsOutwardToGrid() {
        let rect = GeoRect(minLatitude: 12.97163, minLongitude: 77.59461, maxLatitude: 12.98817, maxLongitude: 77.60052)
        let snapped = rect.snappedOutward()
        #expect(snapped.minLatitude <= rect.minLatitude && snapped.minLongitude <= rect.minLongitude)
        #expect(snapped.maxLatitude >= rect.maxLatitude && snapped.maxLongitude >= rect.maxLongitude)
        #expect(abs(snapped.minLatitude - 12.97) < 1e-9 && abs(snapped.maxLatitude - 12.99) < 1e-9)
        #expect(abs(snapped.minLongitude - 77.59) < 1e-9 && abs(snapped.maxLongitude - 77.61) < 1e-9)

        let edge = GeoRect(minLatitude: 89.995, minLongitude: 179.995, maxLatitude: 89.999, maxLongitude: -179.995).snappedOutward()
        #expect(edge.maxLatitude == 90)
        #expect(edge.crossesAntimeridian)
    }
}
