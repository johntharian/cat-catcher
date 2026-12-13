import SwiftUI

/// Saves the sticker as a new cat (name + notes) or as a sighting of an existing cat.
struct AssignCatView: View {
    let model: CatchFlowModel
    let images: any ImageStoring

    @State private var name = ""
    @State private var notes = ""
    @State private var cats: [Cat] = []
    @State private var saveError: String?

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
                        Button {
                            save { try await model.saveAsSighting(of: cat) }
                        } label: {
                            CatChip(cat: cat, images: images)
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
                preview: {
                    PublicSharePreview(stickers: model.sticker.map { [.image($0)] } ?? [], coordinate: model.coordinate)
                }
            )
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
        }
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
        .task(id: cat.coverSighting?.stickerFilename) {
            guard let name = cat.coverSighting?.stickerFilename else { return }
            cover = await StickerImageCache.shared.image(named: name, maxPixelSize: 288, images: images)
        }
    }
}
