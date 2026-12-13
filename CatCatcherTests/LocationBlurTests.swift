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
}
