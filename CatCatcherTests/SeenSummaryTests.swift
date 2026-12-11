import Foundation
import Testing
@testable import CatCatcher

@Suite struct SeenSummaryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func summaryPlural() {
        let threeDaysAgo = now.addingTimeInterval(-3 * 24 * 60 * 60)
        let text = seenSummary(count: 5, lastSeen: threeDaysAgo, now: now, locale: Locale(identifier: "en_US"))
        #expect(text == "Seen 5 times · last seen 3 days ago")
    }

    @Test func summarySingular() {
        let twoHoursAgo = now.addingTimeInterval(-2 * 60 * 60)
        let text = seenSummary(count: 1, lastSeen: twoHoursAgo, now: now, locale: Locale(identifier: "en_US"))
        #expect(text.hasPrefix("Seen once"))
        #expect(text == "Seen once · last seen 2 hours ago")
    }

    @Test func summaryJustNow() {
        #expect(seenSummary(count: 2, lastSeen: now.addingTimeInterval(-20), now: now)
            == "Seen 2 times · last seen just now")
        #expect(seenSummary(count: 1, lastSeen: now.addingTimeInterval(30), now: now)
            == "Seen once · last seen just now")
    }
}
