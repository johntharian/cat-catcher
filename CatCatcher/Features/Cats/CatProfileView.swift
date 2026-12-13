import SwiftData
import SwiftUI

/// One cat: cover sticker, editable name and notes, sightings, delete.
struct CatProfileView: View {
    let onCatRemoved: () -> Void
    /// Called when a pin on the mini map is tapped.
    let onOpenSighting: (UUID) -> Void

    @Environment(\.modelContext) private var modelContext
    /// Looked up by id so a deleted cat yields no result instead of a dead model.
    @Query private var matches: [Cat]

    init(catID: UUID, onCatRemoved: @escaping () -> Void, onOpenSighting: @escaping (UUID) -> Void) {
        self.onCatRemoved = onCatRemoved
        self.onOpenSighting = onOpenSighting
        _matches = Query(filter: #Predicate<Cat> { $0.id == catID })
    }

    var body: some View {
        if let cat = matches.first, !cat.isDeleted {
            CatProfileContent(
                cat: cat, repository: repository,
                onCatRemoved: onCatRemoved, onOpenSighting: onOpenSighting
            )
        } else {
            // Removed elsewhere (e.g. from the Map tab): leave instead of showing a blank screen.
            Theme.cream.ignoresSafeArea()
                .onAppear(perform: onCatRemoved)
        }
    }

    private var repository: CatRepository {
        CatRepository(context: modelContext, images: ImageStore.shared)
    }
}

private struct CatProfileContent: View {
    let cat: Cat
    let repository: CatRepository
    let onCatRemoved: () -> Void
    let onOpenSighting: (UUID) -> Void

    private enum Field { case name, notes }

    // Edited locally and committed through the repository: binding fields to the
    // model would let a failed save's rollback discard the edits.
    @State private var name = ""
    @State private var notes = ""
    /// The values last loaded from or written to the cat. Only fields that differ from these
    /// were edited here, so a stale copy of this profile (e.g. also open in the other tab)
    /// never writes its old values over edits made elsewhere.
    @State private var loadedName = ""
    @State private var loadedNotes = ""
    @State private var isOnScreen = false
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmingDelete = false
    @State private var errorMessage: String?

    private var sightingsNewestFirst: [Sighting] {
        cat.sightings.sorted { $0.capturedAt > $1.capturedAt }
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            Section("Notes") {
                TextField("Add notes", text: $notes, axis: .vertical)
                    .lineLimit(2...8)
                    .focused($focus, equals: .notes)
            }
            if PublicBackend.isConfigured {
                Section {
                    PublicToggle(cat: cat)
                } footer: {
                    Text("Notes are never shared.")
                }
            }
            let pins = mapPins(from: cat.sightings, onlyCat: cat.id)
            if !pins.isEmpty {
                Section {
                    SightingMapView(pins: pins, onSelect: { onOpenSighting($0.id) }, interactive: false)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .accessibilityLabel("Map of \(cat.displayName)'s sightings")
                }
            }
            Section("Sightings") {
                ForEach(sightingsNewestFirst) { sighting in
                    NavigationLink(value: CatsRoute.sighting(sighting.id)) {
                        SightingRow(sighting: sighting, isCover: sighting.id == cat.coverSighting?.id)
                    }
                    .contextMenu {
                        Button("Use as cover", systemImage: "star") { setCover(sighting) }
                    }
                }
            }
            Section {
                Button("Delete cat", role: .destructive) { confirmingDelete = true }
                    .frame(maxWidth: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.cream.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(cat.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            isOnScreen = true
            loadFields()
        }
        .onDisappear {
            isOnScreen = false
            commitEdits()
        }
        .onChange(of: focus) { old, _ in
            if old != nil { commitEdits() }
        }
        // Leaving the app mid-edit keeps no focus change, and it may be killed in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, isOnScreen { commitEdits() }
        }
        .confirmationDialog(deletePrompt, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: deleteCat)
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            if let cover = cat.coverSighting {
                StickerImageView(filename: cover.stickerFilename, maxPixelSize: 600)
                    .frame(height: 200)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            }
            TextField("Unnamed", text: $name)
                .font(.title.bold())
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .onSubmit(commitEdits)
            if let lastSeen = cat.lastSeen {
                Text(seenSummary(count: cat.sightings.count, lastSeen: lastSeen, now: .now))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var deletePrompt: String {
        let count = cat.sightings.count
        return count == 1
            ? "Delete \(cat.displayName) and its only sighting?"
            : "Delete \(cat.displayName) and all \(count) sightings?"
    }

    private func loadFields() {
        name = cat.name ?? ""
        notes = cat.notes ?? ""
        loadedName = name
        loadedNotes = notes
    }

    private var isDirty: Bool { name != loadedName || notes != loadedNotes }

    /// Writes the fields edited here (only those), keeping the cat's current value for the other.
    private func commitEdits() {
        guard isDirty, !cat.isDeleted, cat.modelContext != nil else { return }
        let newName = name != loadedName ? trimmedOrNil(name) : cat.name
        let newNotes = notes != loadedNotes ? trimmedOrNil(notes) : cat.notes
        do {
            if newName != cat.name || newNotes != cat.notes {
                try repository.update(cat, name: newName, notes: newNotes)
            }
            // Kept dirty on failure, so the edit is retried on the next commit.
            loadedName = name
            loadedNotes = notes
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func trimmedOrNil(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func setCover(_ sighting: Sighting) {
        do {
            try repository.setCover(sighting, for: cat)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCat() {
        do {
            try repository.deleteCat(cat)
            onCatRemoved()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// A sighting in the profile list: sticker thumbnail, date, place.
private struct SightingRow: View {
    let sighting: Sighting
    let isCover: Bool

    var body: some View {
        HStack(spacing: 12) {
            StickerImageView(filename: sighting.stickerFilename, maxPixelSize: 160)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(sighting.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.body.weight(.semibold))
                if let place = sighting.placeName {
                    Text(place)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer()
            if isCover {
                Image(systemName: "star.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Cover")
            }
        }
    }
}
