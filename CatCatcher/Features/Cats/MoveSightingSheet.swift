import SwiftData
import SwiftUI

/// Lists the other cats; picking one moves the sighting there, after a warning
/// when the move would remove the sighting's current cat.
struct MoveSightingSheet: View {
    let sighting: Sighting
    /// Shown before moving when this is the cat's only sighting.
    let warning: String?
    let onMove: (Cat) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query private var cats: [Cat]
    @State private var pendingTarget: Cat?

    private var otherCats: [Cat] {
        cats
            .filter { $0.id != sighting.cat?.id }
            .sorted { ($0.lastSeen ?? .distantPast) > ($1.lastSeen ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if otherCats.isEmpty {
                    Text("There are no other cats yet.")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(otherCats) { cat in
                        Button { pick(cat) } label: {
                            HStack(spacing: 12) {
                                if let cover = cat.coverSighting {
                                    StickerImageView(filename: cover.stickerFilename, maxPixelSize: 160)
                                        .frame(width: 52, height: 52)
                                }
                                Text(cat.displayName)
                                    .font(.headline)
                                    .foregroundStyle(Theme.primaryText)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("Move to…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert(
                "Move this sighting?",
                isPresented: Binding(get: { pendingTarget != nil }, set: { if !$0 { pendingTarget = nil } }),
                presenting: pendingTarget
            ) { target in
                Button("Move", role: .destructive) { onMove(target) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(warning ?? "")
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
    }

    private func pick(_ cat: Cat) {
        if warning != nil {
            pendingTarget = cat
        } else {
            onMove(cat)
        }
    }
}
