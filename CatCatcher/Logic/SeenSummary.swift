import Foundation

/// "Seen N times · last seen X ago", or "Seen once · last seen X ago" when N == 1.
/// `locale` defaults to the user's locale; tests pin it for stable output.
func seenSummary(count: Int, lastSeen: Date, now: Date, locale: Locale = .current) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    formatter.locale = locale
    let ago = formatter.localizedString(for: lastSeen, relativeTo: now)
    let times = count == 1 ? "once" : "\(count) times"
    return "Seen \(times) · last seen \(ago)"
}
