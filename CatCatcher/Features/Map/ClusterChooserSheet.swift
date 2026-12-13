import SwiftData
import SwiftUI

/// Lists the sightings in a map cluster that can't be split by zooming,
/// newest first; tapping one picks it. A cluster can mix your own sightings with
/// other people's public ones; theirs are listed from what the map already has.
struct ClusterChooserSheet: View {
    let onPick: (MapPin) -> Void
    private let ownPins: [UUID: MapPin]
    private let othersPins: [MapPin]

    /// Your own sightings, looked up by id, so ones deleted meanwhile simply drop out.
    @Query private var sightings: [Sighting]

    init(pins: [MapPin], onPick: @escaping (MapPin) -> Void) {
        self.onPick = onPick
        ownPins = Dictionary(
            pins.filter { !$0.isOthers }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        othersPins = pins.filter(\.isOthers)
        let sightingIDs = Array(ownPins.keys)
        _sightings = Query(
            filter: #Predicate<Sighting> { sightingIDs.contains($0.id) },
            sort: \.capturedAt,
            order: .reverse
        )
    }

    private enum Item: Identifiable {
        case own(Sighting, MapPin)
        case others(MapPin)

        var id: UUID {
            switch self {
            case .own(let sighting, _): sighting.id
            case .others(let pin): pin.id
            }
        }

        var capturedAt: Date {
            switch self {
            case .own(let sighting, _): sighting.capturedAt
            case .others(let pin): pin.capturedAt
            }
        }

        var pin: MapPin {
            switch self {
            case .own(_, let pin), .others(let pin): pin
            }
        }
    }

    private var items: [Item] {
        let own = sightings.filter { !$0.isDeleted }.compactMap { sighting in
            ownPins[sighting.id].map { Item.own(sighting, $0) }
        }
        return (own + othersPins.map(Item.others)).sorted { $0.capturedAt > $1.capturedAt }
    }

    var body: some View {
        let items = items
        NavigationStack {
            List(items) { item in
                Button {
                    onPick(item.pin)
                } label: {
                    switch item {
                    case .own(let sighting, _): ClusterChooserRow(sighting: sighting)
                    case .others(let pin): OthersChooserRow(pin: pin)
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.white.opacity(0.7))
            }
            .scrollContentBackground(.hidden)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("\(items.count) sightings here")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fontDesign(.rounded)
        .tint(.orange)
    }
}

/// Another person's sighting in the chooser: ringed sticker, cat name, owner, date, rough area.
private struct OthersChooserRow: View {
    let pin: MapPin

    var body: some View {
        HStack(spacing: 12) {
            RemoteStickerImage(url: pin.remoteStickerURL, maxPixelSize: 160)
                .frame(width: 44, height: 44)
                .padding(4)
                .background(Circle().fill(Color.white.opacity(0.3)))
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(pin.catName ?? "Unnamed")
                    .font(.body.weight(.semibold))
                if let owner = pin.ownerName {
                    Text("Caught by @\(owner)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.accentText)
                }
                Text(pin.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                if let area = pin.areaName {
                    Text("Seen around \(area)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// Sticker, cat name, date and place for one sighting in the chooser.
private struct ClusterChooserRow: View {
    let sighting: Sighting

    var body: some View {
        HStack(spacing: 12) {
            StickerImageView(filename: sighting.stickerFilename, maxPixelSize: 160)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(sighting.cat?.displayName ?? "Unnamed")
                    .font(.body.weight(.semibold))
                Text(sighting.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline)
                if let place = sighting.placeName {
                    Text(place)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
