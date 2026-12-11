import Testing
@testable import CatCatcher

@Suite struct PlaceNamerTests {
    @Test func streetAndLocality() {
        #expect(PlaceNamer.format(street: "Baker Street", locality: "London") == "Baker Street, London")
    }

    @Test func localityAlone() {
        #expect(PlaceNamer.format(street: nil, locality: "London") == "London")
        #expect(PlaceNamer.format(street: "  ", locality: "London") == "London")
        #expect(PlaceNamer.format(street: "London", locality: "London") == "London")
    }

    @Test func nilWithoutLocality() {
        #expect(PlaceNamer.format(street: nil, locality: nil) == nil)
        #expect(PlaceNamer.format(street: "Baker Street", locality: nil) == nil)
    }
}
