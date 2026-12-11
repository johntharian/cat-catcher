import SwiftData
import SwiftUI

/// Screens pushed from the Cats tab. Routes carry ids, not models, so a
/// deleted cat or sighting is looked up afresh and simply isn't rendered.
enum CatsRoute: Hashable {
    case cat(UUID)
    case sighting(UUID)
}

/// The soft cream background shared by the Cats screens.
let catsBackground = Color(red: 1.0, green: 0.97, blue: 0.93)

/// The Cats tab: every cat's cover sticker, most recently seen first.
struct CatGridView: View {
    // @Query tracks inserts and changes; the order is applied in memory by
    // last sighting, matching CatRepository.allCatsByRecentSighting().
    @Query private var cats: [Cat]
    @State private var path: [CatsRoute] = []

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
            .background(catsBackground.ignoresSafeArea())
            .navigationTitle("Cats")
            .navigationDestination(for: CatsRoute.self) { route in
                switch route {
                case .cat(let id):
                    CatProfileView(
                        catID: id,
                        onCatRemoved: popToGrid,
                        onOpenSighting: { path.append(.sighting($0)) }
                    )
                case .sighting(let id):
                    SightingDetailView(sightingID: id, onCatRemoved: popToGrid)
                }
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
    }

    private func popToGrid() {
        path.removeAll()
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "cat")
                .font(.system(size: 56))
                .foregroundStyle(.orange.opacity(0.6))
            Text("No cats yet. Tap the camera to catch your first one.")
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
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
                    StickerImageView(filename: sticker)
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
