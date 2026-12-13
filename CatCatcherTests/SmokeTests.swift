import Testing
@testable import CatCatcher

@Test func appTabsExist() {
    #expect(AppTab.allCases.count == 3)
}

/// The test host must never sync or fetch the public map.
@Test @MainActor func testHostIsDetected() {
    #expect(PublicBackend.isRunningTests)
    #expect(PublicMapFeed.make() == nil)
}
