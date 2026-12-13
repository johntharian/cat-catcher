import SwiftData
import SwiftUI

/// The Map tab: every located sighting pinned as its sticker, with a one-cat filter.
/// When the public map is configured, other people's public cats in view are added
/// (ringed); the one-cat filter shows only that cat.
struct MapTabView: View {
    @Query private var sightings: [Sighting]
    @Query private var cats: [Cat]
    @State private var path: [CatsRoute] = []
    @State private var catFilter: UUID?
    /// Other people's pins; nil when the public map isn't configured (the map is then as v1).
    @State private var feed = PublicMapFeed.make()
    /// Whether the map itself is on screen (not another tab, not under a pushed screen).
    @State private var mapIsVisible = false
    @Environment(\.scenePhase) private var scenePhase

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
        let ownPins = mapPins(from: sightings, onlyCat: onlyCat)
        let pins = ownPins + othersPins(showing: onlyCat, ownSightingIDs: Set(sightings.map(\.id)))
        NavigationStack(path: $path) {
            SightingMapView(
                pins: pins,
                onSelect: open,
                fitID: onlyCat,
                onRegionChange: feed.map { feed in { feed.regionChanged($0) } }
            )
            .ignoresSafeArea(edges: .horizontal)
            .overlay(alignment: .bottom) {
                if pins.isEmpty { emptyHint }
            }
            .overlay(alignment: .top) {
                if onlyCat == nil, feed?.unreachable == true { unreachableNote }
            }
            .animation(.easeInOut(duration: 0.25), value: feed?.unreachable)
            // The public layer only fetches while the map is on screen and the app is active.
            .onAppear {
                mapIsVisible = true
                updateFeedActivity()
            }
            .onDisappear {
                mapIsVisible = false
                updateFeedActivity()
            }
            .navigationTitle(filteredCat?.displayName ?? "Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            // Same screens as the Cats tab; a sighting's cat name opens the cat from here.
            .navigationDestination(for: CatsRoute.self) { route in
                CatsRouteDestination(
                    route: route, path: $path, sightingLinksToCat: true,
                    onBlockedOwner: { owner in
                        feed?.hideOwner(owner)
                        feed?.refresh()
                    }
                )
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
        // A filtered cat that gets removed falls back to showing every cat.
        .onChange(of: filteredCat == nil) { _, missing in
            if missing { catFilter = nil }
        }
        .onChange(of: scenePhase) { updateFeedActivity() }
        .onReceive(NotificationCenter.default.publisher(for: .publicOwnerUnblocked)) { note in
            if let owner = note.object as? UUID { feed?.showOwner(owner) }
        }
    }

    /// Other people's pins, unless one of your cats is filtered. Never your own sightings,
    /// even if the server sent one (e.g. from an earlier session): those come from local data.
    private func othersPins(showing onlyCat: UUID?, ownSightingIDs: Set<UUID>) -> [MapPin] {
        guard onlyCat == nil, let feed else { return [] }
        return feed.pins.filter { !ownSightingIDs.contains($0.id) }
    }

    private func updateFeedActivity() {
        if mapIsVisible, scenePhase == .active {
            feed?.resume()
        } else {
            feed?.pause()
        }
    }

    private func open(_ pin: MapPin) {
        if pin.isOthers, let owner = pin.ownerID {
            path.append(.publicCat(ownerID: owner, catID: pin.catID))
        } else {
            path.append(.sighting(pin.id))
        }
    }

    private var unreachableNote: some View {
        Label("Can't reach the public map right now", systemImage: "wifi.slash")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 8)
            .transition(.opacity)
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
