import Foundation

/// "Seen N times · last seen X ago", or "Seen once · last seen X ago" when N == 1.
/// Within a minute of `now` (or if `lastSeen` is in the future) the tail is
/// "last seen just now". Copy is English-only, so `locale` defaults to en_US.
func seenSummary(
    count: Int, lastSeen: Date, now: Date, locale: Locale = Locale(identifier: "en_US")
) -> String {
    let times = count == 1 ? "once" : "\(count) times"
    let ago: String
    if now.timeIntervalSince(lastSeen) < 60 {
        ago = "just now"
    } else {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = locale
        ago = formatter.localizedString(for: lastSeen, relativeTo: now)
    }
    return "Seen \(times) · last seen \(ago)"
}
