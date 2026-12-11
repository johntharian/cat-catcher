import SwiftData
import SwiftUI

/// Screens pushed from the Map tab, by id like `CatsRoute`.
enum MapRoute: Hashable {
    case sighting(UUID)
}

/// The Map tab: every located sighting pinned as its sticker, with a one-cat filter.
struct MapTabView: View {
    @Query private var sightings: [Sighting]
    @Query private var cats: [Cat]
    @State private var path: [MapRoute] = []
    @State private var catFilter: UUID?

    /// The filtered cat, if it still exists.
    private var filteredCat: Cat? {
        guard let catFilter else { return nil }
        return cats.first { $0.id == catFilter && !$0.isDeleted }
    }

    private var catsByName: [Cat] {
        cats.filter { !$0.isDeleted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        let onlyCat = filteredCat?.id
        let pins = mapPins(from: sightings, onlyCat: onlyCat)
        NavigationStack(path: $path) {
            SightingMapView(
                pins: pins,
                onSelect: { path.append(.sighting($0)) },
                fitID: onlyCat
            )
            .ignoresSafeArea(edges: .horizontal)
            .overlay(alignment: .bottom) {
                if pins.isEmpty { emptyHint }
            }
            .navigationTitle(filteredCat?.displayName ?? "Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            .navigationDestination(for: MapRoute.self) { route in
                switch route {
                case .sighting(let id):
                    SightingDetailView(sightingID: id, onCatRemoved: { path.removeAll() })
                }
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
        // A filtered cat that gets removed falls back to showing every cat.
        .onChange(of: filteredCat == nil) { _, missing in
            if missing { catFilter = nil }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $catFilter) {
                Text("All cats").tag(UUID?.none)
                ForEach(catsByName) { cat in
                    Text(cat.displayName).tag(Optional(cat.id))
                }
            }
        } label: {
            Label(
                "Filter",
                systemImage: filteredCat == nil
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill"
            )
        }
    }

    private var emptyHint: some View {
        Text(filteredCat == nil
             ? "Cats you catch will show up here."
             : "\(filteredCat?.displayName ?? "This cat") has no sightings with a location.")
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .padding(24)
    }
}
