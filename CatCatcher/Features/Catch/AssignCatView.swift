import SwiftUI

/// Saves the sticker as a new cat (name + notes) or as a sighting of an existing cat.
struct AssignCatView: View {
    let model: CatchFlowModel
    let images: any ImageStoring

    @State private var name = ""
    @State private var notes = ""
    @State private var cats: [Cat] = []
    @State private var saveError: String?
    /// Seen before with "Show on public map" on: the picked private cat, confirmed before saving.
    @State private var confirmingCat: Cat?
    /// The cat being confirmed, kept after `confirmingCat` clears so the dismissal can save it.
    @State private var pendingCat: Cat?
    /// Whether the confirm sheet ended with Share; read when it has gone away.
    @State private var confirmedShare = false
    /// The cat to save privately after its share was cancelled, once the person has been told.
    @State private var savingPrivately: Cat?
    /// An already public cat picked with the switch off: adding to it shares this photo too.
    @State private var confirmingPublicCat: Cat?

    var body: some View {
        VStack(spacing: 20) {
            if let sticker = model.sticker {
                Image(decorative: sticker, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 160)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .padding(.top, 56)
            }
            switch model.assignMode {
            case .newCat: newCatForm
            case .seenBefore: seenBeforeRow
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .overlay(alignment: .topLeading) {
            Button { model.backToReveal() } label: {
                Image(systemName: "chevron.left")
                    .font(.title3.bold())
                    .frame(width: 44, height: 44)
                    .background(.thinMaterial, in: Circle())
            }
            .accessibilityLabel("Back")
            .padding(.leading, 64)
            .padding(.top, 8)
            .foregroundStyle(.primary)
        }
        .disabled(model.isSaving)
        .onAppear { cats = model.rankedCats() }
        .alert("Couldn't save", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .sheet(item: $confirmingCat, onDismiss: finishConfirm) { cat in
            ShareConfirmSheet(
                preview: sharePreview(adding: cat),
                onShare: {
                    confirmedShare = true
                    confirmingCat = nil
                },
                onCancel: { confirmingCat = nil }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.cream.ignoresSafeArea())
            .fontDesign(.rounded)
            .tint(.orange)
        }
        .alert(
            "Saving privately",
            isPresented: Binding(get: { savingPrivately != nil }, set: { if !$0 { savingPrivately = nil } }),
            presenting: savingPrivately
        ) { cat in
            Button("OK") { saveSighting(of: cat) }
        } message: { cat in
            Text("\(cat.displayName) stays off the public map. You can share it later from its profile.")
        }
        .alert(
            "Share this photo?",
            isPresented: Binding(get: { confirmingPublicCat != nil }, set: { if !$0 { confirmingPublicCat = nil } }),
            presenting: confirmingPublicCat
        ) { cat in
            Button("Cancel", role: .cancel) {}
            Button("Share") { saveSighting(of: cat) }
        } message: { cat in
            Text("\(cat.displayName) is on the public map. This photo will be shared too, roughly where it was taken.")
        }
    }

    private var newCatForm: some View {
        VStack(spacing: 14) {
            Text("New cat")
                .font(.title.bold())
            TextField("Name (optional)", text: $name)
                .textInputAutocapitalization(.words)
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 16))
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(2...5)
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 16))
            publicToggle
            Button(model.isSaving ? "Saving…" : "Save") {
                save { try await model.saveAsNewCat(name: name, notes: notes) }
            }
            .buttonStyle(CatchButtonStyle(prominent: true))
            .padding(.top, 6)
        }
    }

    private var seenBeforeRow: some View {
        VStack(spacing: 14) {
            Text("Who is it?")
                .font(.title.bold())
            Text("Tap the cat you saw.")
                .foregroundStyle(Theme.secondaryText)
            publicToggle
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(cats) { cat in
                        Button { pick(cat) } label: {
                            CatChip(cat: cat, images: images, showsPublic: PublicBackend.isConfigured && cat.isPublic)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 8)
            }
            if model.isSaving {
                ProgressView()
            }
        }
    }

    /// "Show on public map": the gate runs now, and the choice is applied after the save.
    @ViewBuilder
    private var publicToggle: some View {
        if PublicBackend.isConfigured {
            PublicToggle(
                makePublic: Binding(get: { model.makePublic }, set: { model.makePublic = $0 }),
                // Seen before: the cat isn't known yet, so its share is confirmed when it's picked.
                confirmsLater: model.assignMode == .seenBefore,
                preview: {
                    PublicSharePreview(stickers: model.sticker.map { [.image($0)] } ?? [], coordinate: model.coordinate)
                }
            )
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    /// A private cat with "Show on public map" on is confirmed first, showing all its stickers,
    /// since sharing it publishes its earlier sightings too. A public cat picked with the switch
    /// off is confirmed too: its new sighting goes public with it.
    private func pick(_ cat: Cat) {
        guard !model.isSaving, confirmingCat == nil, confirmingPublicCat == nil else { return }
        if model.makePublic, !cat.isPublic {
            confirmedShare = false
            pendingCat = cat
            confirmingCat = cat
        } else if !model.makePublic, cat.isPublic, PublicBackend.isConfigured {
            confirmingPublicCat = cat
        } else {
            saveSighting(of: cat)
        }
    }

    /// Runs once the confirm sheet has gone, so the flow never closes under it.
    private func finishConfirm() {
        guard let cat = pendingCat else { return }
        pendingCat = nil
        if confirmedShare {
            saveSighting(of: cat)
        } else {
            model.makePublic = false
            savingPrivately = cat
        }
    }

    private func saveSighting(of cat: Cat) {
        save { try await model.saveAsSighting(of: cat) }
    }

    /// The new sticker first, then the cat's stickers newest first; the map uses the new spot,
    /// else the cat's latest located sighting.
    private func sharePreview(adding cat: Cat) -> PublicSharePreview {
        let newestFirst = cat.sightings.sorted { $0.capturedAt > $1.capturedAt }
        let new: [PublicSharePreview.Sticker] = model.sticker.map { [.image($0)] } ?? []
        return PublicSharePreview(
            stickers: new + newestFirst.map { .file($0.stickerFilename) },
            coordinate: model.coordinate ?? newestFirst.lazy.compactMap(\.coordinate).first
        )
    }

    private func save(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}

/// A cat's cover sticker and name, for the "Seen before" row.
private struct CatChip: View {
    let cat: Cat
    let images: any ImageStoring
    /// A small globe in the corner for cats already on the public map.
    var showsPublic = false
    @State private var cover: CGImage?

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let cover {
                    Image(decorative: cover, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "cat.fill").font(.largeTitle).foregroundStyle(.orange.opacity(0.5))
                }
            }
            .frame(width: 96, height: 96)
            Text(cat.displayName)
                .font(.subheadline.bold())
                .lineLimit(1)
        }
        .frame(width: 116)
        .padding(.vertical, 12)
        .background(.background, in: RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .topTrailing) {
            if showsPublic {
                Image(systemName: "globe.europe.africa.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .padding(8)
                    .accessibilityLabel("On the public map")
            }
        }
        .task(id: cat.coverSighting?.stickerFilename) {
            guard let name = cat.coverSighting?.stickerFilename else { return }
            cover = await StickerImageCache.shared.image(named: name, maxPixelSize: 288, images: images)
        }
    }
}
