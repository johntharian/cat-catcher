import SwiftData
import SwiftUI

/// Screens pushed from the Cats and Map tabs. Routes carry ids, not models, so a
/// deleted cat or sighting is looked up afresh and its screen closes itself.
enum CatsRoute: Hashable {
    case cat(UUID)
    case sighting(UUID)
    /// Another person's public cat (read-only), opened from the Map tab.
    case publicCat(ownerID: UUID, catID: UUID)
}

/// The screen for a `CatsRoute`, shared by the Cats and Map navigation stacks.
struct CatsRouteDestination: View {
    let route: CatsRoute
    @Binding var path: [CatsRoute]
    /// Whether a sighting's cat name opens that cat's profile. Off in the Cats tab,
    /// where a sighting is only ever reached from its cat's profile.
    let sightingLinksToCat: Bool
    /// Called after the person blocks another cat's owner (the cat's screen has closed).
    var onBlockedOwner: ((UUID) -> Void)? = nil

    var body: some View {
        switch route {
        case .cat(let id):
            CatProfileView(
                catID: id,
                onCatRemoved: { path.removeAll() },
                onOpenSighting: { path.append(.sighting($0)) }
            )
        case .sighting(let id):
            SightingDetailView(
                sightingID: id,
                onCatRemoved: { path.removeAll() },
                onOpenCat: catLink
            )
        case .publicCat(let ownerID, let catID):
            PublicCatView(ownerID: ownerID, catID: catID) { blocked in
                if let index = path.lastIndex(of: route) {
                    path.removeSubrange(index...)
                }
                onBlockedOwner?(blocked)
            }
        }
    }

    private var catLink: ((UUID) -> Void)? {
        guard sightingLinksToCat else { return nil }
        let path = $path
        return { id in Self.openCat(id, in: path) }
    }

    /// Goes back to the cat's profile if it's already in the stack, else pushes it.
    private static func openCat(_ id: UUID, in path: Binding<[CatsRoute]>) {
        if let index = path.wrappedValue.lastIndex(of: .cat(id)) {
            path.wrappedValue.removeSubrange((index + 1)...)
        } else {
            path.wrappedValue.append(.cat(id))
        }
    }
}

/// The Cats tab: every cat's cover sticker, most recently seen first.
struct CatGridView: View {
    // @Query tracks inserts and changes; the order is applied in memory by
    // last sighting, matching CatRepository.allCatsByRecentSighting().
    @Query private var cats: [Cat]
    /// Owned by RootTabView so a finished catch can return to the grid.
    @Binding var path: [CatsRoute]
    @State private var showingSettings = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    private var sortedCats: [Cat] {
        cats.sorted { ($0.lastSeen ?? .distantPast) > ($1.lastSeen ?? .distantPast) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if cats.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(sortedCats) { cat in
                                NavigationLink(value: CatsRoute.cat(cat.id)) {
                                    CatGridCell(cat: cat)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("Cats")
            .toolbar {
                // Settings only hold public map options, so there's nothing to show without it.
                if PublicBackend.isConfigured {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                // A notice is waiting in Settings.
                                .overlay(alignment: .topTrailing) {
                                    if !SyncEngine.shared.lostOwnerIDs.isEmpty {
                                        Circle().fill(.red).frame(width: 8, height: 8).offset(x: 3, y: -3)
                                    }
                                }
                        }
                        .accessibilityLabel("Settings")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .navigationDestination(for: CatsRoute.self) { route in
                CatsRouteDestination(route: route, path: $path, sightingLinksToCat: false)
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "cat")
                .font(.system(size: 56))
                .foregroundStyle(.orange.opacity(0.6))
            Text("No cats yet. Tap the camera to catch your first one.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(40)
    }
}

/// One cat in the grid: its cover sticker on a soft tile, with its name below.
private struct CatGridCell: View {
    let cat: Cat

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let sticker = cat.coverSighting?.stickerFilename {
                    StickerImageView(filename: sticker, maxPixelSize: 360)
                } else {
                    Color.clear
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 20))
            Text(cat.displayName)
                .font(.subheadline.bold())
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
