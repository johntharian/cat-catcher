import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One sighting: large sticker, original photo, when and where, and actions.
struct SightingDetailView: View {
    /// Called when deleting or moving this sighting removed its cat.
    let onCatRemoved: () -> Void
    /// Opens the sighting's cat; nil hides the link (e.g. when we came from that cat).
    let onOpenCat: ((UUID) -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// Looked up by id so a deleted sighting yields no result instead of a dead model.
    @Query private var matches: [Sighting]

    init(sightingID: UUID, onCatRemoved: @escaping () -> Void, onOpenCat: ((UUID) -> Void)? = nil) {
        self.onCatRemoved = onCatRemoved
        self.onOpenCat = onOpenCat
        _matches = Query(filter: #Predicate<Sighting> { $0.id == sightingID })
    }

    var body: some View {
        if let sighting = matches.first, !sighting.isDeleted {
            SightingDetailContent(
                sighting: sighting,
                repository: CatRepository(context: modelContext, images: ImageStore.shared),
                onCatRemoved: onCatRemoved,
                onOpenCat: onOpenCat
            )
        } else {
            // Removed elsewhere (e.g. from another tab): close instead of showing a blank screen.
            Theme.cream.ignoresSafeArea()
                .onAppear { dismiss() }
        }
    }
}

private struct SightingDetailContent: View {
    let sighting: Sighting
    let repository: CatRepository
    let onCatRemoved: () -> Void
    let onOpenCat: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var choosingCat = false
    @State private var copied = false
    @State private var errorMessage: String?

    private var sticker: StickerTransferable {
        StickerTransferable(filename: sighting.stickerFilename)
    }

    /// "This is <name>'s only sighting; this will remove <name>." when removing it removes the cat.
    private var removalWarning: String? {
        guard repository.wouldRemoveCat(removing: sighting), let cat = sighting.cat else { return nil }
        return "This is \(cat.displayName)'s only sighting; this will remove \(cat.displayName)."
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                StickerImageView(filename: sighting.stickerFilename, maxPixelSize: 840)
                    .frame(height: 280)
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
                    .padding(.top, 8)

                if let onOpenCat, let cat = sighting.cat {
                    Button { onOpenCat(cat.id) } label: {
                        HStack(spacing: 6) {
                            Text(cat.displayName)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.bold())
                        }
                        .font(.title3.bold())
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.8), in: Capsule())
                    }
                    .accessibilityHint("Opens \(cat.displayName)'s profile")
                }

                VStack(spacing: 4) {
                    Text(sighting.capturedAt.formatted(date: .long, time: .shortened))
                        .font(.headline)
                    if let place = sighting.placeName {
                        Text(place)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }

                actions

                StickerImageView(filename: sighting.photoFilename)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .accessibilityLabel("Original photo")

                let pins = mapPins(from: [sighting], onlyCat: nil)
                if !pins.isEmpty {
                    SightingMapView(pins: pins, onSelect: { _ in }, interactive: false)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .accessibilityLabel("Map")
                }
            }
            .padding(20)
        }
        .background(Theme.cream.ignoresSafeArea())
        .navigationTitle(sighting.cat?.displayName ?? "Sighting")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Delete this sighting?", isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            if let removalWarning { Text(removalWarning) }
        }
        .sheet(isPresented: $choosingCat) {
            MoveSightingSheet(sighting: sighting, warning: removalWarning, onMove: move)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ShareLink(
                    item: sticker,
                    preview: SharePreview(sighting.cat?.displayName ?? "Cat sticker")
                ) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(CatchButtonStyle(prominent: true))
                Button(action: copySticker) {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(CatchButtonStyle(prominent: false))
            }
            HStack(spacing: 12) {
                Button { choosingCat = true } label: {
                    Label("Move to another cat", systemImage: "arrow.right.arrow.left")
                }
                .buttonStyle(CatchButtonStyle(prominent: false))
                Button(role: .destructive) { confirmingDelete = true } label: {
                    Label("Delete", systemImage: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(CatchButtonStyle(prominent: false))
                .frame(maxWidth: 120)
            }
        }
        .labelStyle(.titleAndIcon)
    }

    private func copySticker() {
        do {
            UIPasteboard.general.setData(try sticker.pngData(), forPasteboardType: UTType.png.identifier)
            copied = true
        } catch {
            errorMessage = "Couldn't copy the sticker."
        }
    }

    private func delete() {
        do {
            handle(try repository.deleteSighting(sighting))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func move(to target: Cat) {
        choosingCat = false
        do {
            handle(try repository.moveSighting(sighting, to: target))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handle(_ outcome: RemovalOutcome) {
        switch outcome {
        case .catRemoved: onCatRemoved()
        case .sightingRemoved: dismiss()
        }
    }
}
