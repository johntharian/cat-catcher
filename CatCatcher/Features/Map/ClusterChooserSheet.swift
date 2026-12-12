import SwiftData
import SwiftUI

/// Lists the sightings in a map cluster that can't be split by zooming,
/// newest first; tapping one picks it.
struct ClusterChooserSheet: View {
    let onPick: (UUID) -> Void

    /// Looked up by id, so sightings deleted meanwhile simply drop out.
    @Query private var sightings: [Sighting]

    init(sightingIDs: [UUID], onPick: @escaping (UUID) -> Void) {
        self.onPick = onPick
        _sightings = Query(
            filter: #Predicate<Sighting> { sightingIDs.contains($0.id) },
            sort: \.capturedAt,
            order: .reverse
        )
    }

    var body: some View {
        NavigationStack {
            List(sightings.filter { !$0.isDeleted }) { sighting in
                Button {
                    onPick(sighting.id)
                } label: {
                    ClusterChooserRow(sighting: sighting)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.white.opacity(0.7))
            }
            .scrollContentBackground(.hidden)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("\(sightings.count) sightings here")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fontDesign(.rounded)
        .tint(.orange)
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
