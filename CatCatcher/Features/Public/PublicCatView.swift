import SwiftUI

/// Another person's public cat, read-only: cover sticker, name, "Caught by @name", its
/// stickers, and each sighting's photo, date and rough area. There is no location beyond
/// the area name and nothing to edit. The "…" menu reports the cat or blocks its owner.
struct PublicCatView: View {
    let ownerID: UUID
    let catID: UUID
    /// Called once the owner is blocked; the caller closes this screen and drops their pins.
    let onBlocked: (UUID) -> Void

    private enum Phase: Equatable {
        case loading
        case loaded(PublicCatDetail)
        /// Removed, hidden by moderation, or its owner blocked.
        case gone
        case failed
    }

    @State private var phase: Phase = .loading
    @State private var choosingReason = false
    @State private var confirmingBlock = false
    @State private var isWorking = false
    @State private var showingThanks = false
    @State private var actionFailed = false

    init(ownerID: UUID, catID: UUID, onBlocked: @escaping (UUID) -> Void) {
        self.ownerID = ownerID
        self.catID = catID
        self.onBlocked = onBlocked
    }

    private var detail: PublicCatDetail? {
        if case .loaded(let detail) = phase { detail } else { nil }
    }

    private var ownerHandle: String? {
        detail?.displayName.map { "@\($0)" }
    }

    var body: some View {
        content
            .scrollContentBackground(.hidden)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle(detail.map { $0.name ?? "Unnamed" } ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if detail != nil {
                    ToolbarItem(placement: .topBarTrailing) { moreMenu }
                }
            }
            .task { await load() }
            .confirmationDialog(
                "Why are you reporting this cat?", isPresented: $choosingReason, titleVisibility: .visible
            ) {
                ForEach(ReportReason.allCases, id: \.self) { reason in
                    Button(reason.rawValue) { report(reason) }
                }
            }
            .confirmationDialog(
                "Block \(ownerHandle ?? "this person")?", isPresented: $confirmingBlock, titleVisibility: .visible
            ) {
                Button("Block", role: .destructive, action: block)
            } message: {
                Text("You won't see any of their cats.")
            }
            .alert("Thanks — we'll take a look.", isPresented: $showingThanks) {
                Button("OK", role: .cancel) {}
            }
            .alert("Can't reach the public map right now", isPresented: $actionFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Please try again later.")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .gone:
            message("This cat isn't on the public map any more.")
        case .failed:
            VStack(spacing: 14) {
                message("Can't reach the public map right now")
                Button("Try again") {
                    phase = .loading
                    Task { await load() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let detail):
            loaded(detail)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.secondaryText)
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loaded(_ detail: PublicCatDetail) -> some View {
        List {
            Section {
                header(detail)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            if detail.sightings.count > 1 {
                Section("Stickers") {
                    stickerGrid(detail.sightings)
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                }
            }
            Section("Sightings") {
                ForEach(detail.sightings) { sighting in
                    PublicSightingCell(sighting: sighting)
                }
            }
        }
    }

    private func header(_ detail: PublicCatDetail) -> some View {
        let cover = detail.sightings.first { $0.id == detail.coverSightingID } ?? detail.sightings.first
        return VStack(spacing: 8) {
            RemoteStickerImage(url: cover?.stickerURL, maxPixelSize: 600)
                .frame(height: 200)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            Text(detail.name ?? "Unnamed")
                .font(.title.bold())
                .multilineTextAlignment(.center)
            if let handle = detail.displayName {
                Text("Caught by @\(handle)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
            Text(detail.sightings.count == 1 ? "1 sighting" : "\(detail.sightings.count) sightings")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private func stickerGrid(_ sightings: [PublicSightingDetail]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(sightings) { sighting in
                RemoteStickerImage(url: sighting.stickerURL, maxPixelSize: 220)
                    .frame(height: 64)
                    .accessibilityLabel("Sticker from \(sighting.capturedAt.formatted(date: .abbreviated, time: .omitted))")
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Report cat", systemImage: "exclamationmark.bubble") { choosingReason = true }
            Button("Block \(ownerHandle ?? "this person")", systemImage: "hand.raised", role: .destructive) {
                confirmingBlock = true
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .disabled(isWorking)
    }

    private func load() async {
        guard let store = SupabasePublicStore.shared else {
            phase = .gone
            return
        }
        do {
            let detail = try await store.fetchCat(ownerID: ownerID, catID: catID)
            phase = detail.map(Phase.loaded) ?? .gone
        } catch is CancellationError {
            // The screen went away.
        } catch {
            if case .loaded = phase { return } // Keep what is shown.
            phase = .failed
        }
    }

    private func report(_ reason: ReportReason) {
        guard let store = SupabasePublicStore.shared else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                // A repeat report by the same person is not an error, so it thanks them too.
                try await store.report(ownerID: ownerID, catID: catID, reason: reason)
                showingThanks = true
            } catch {
                actionFailed = true
            }
        }
    }

    private func block() {
        guard let store = SupabasePublicStore.shared else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await store.block(userID: ownerID)
                onBlocked(ownerID)
            } catch {
                actionFailed = true
            }
        }
    }
}

/// One sighting of another person's cat: its photo, date, and rough area.
private struct PublicSightingCell: View {
    let sighting: PublicSightingDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let photo = sighting.photoURL {
                RemotePhoto(url: photo)
            }
            HStack(spacing: 10) {
                RemoteStickerImage(url: sighting.stickerURL, maxPixelSize: 160)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sighting.capturedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.body.weight(.semibold))
                    if let area = sighting.areaName {
                        Text("Seen around \(area)")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A sighting photo from the server, rounded, with a soft placeholder while it loads.
private struct RemotePhoto: View {
    let url: URL
    @State private var image: CGImage?

    private static let maxPixelSize = 1200

    init(url: URL) {
        self.url = url
        _image = State(initialValue: RemoteImageLoader.shared.cached(url, maxPixelSize: Self.maxPixelSize))
    }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.orange.opacity(0.08))
                    .frame(height: 220)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.title)
                            .foregroundStyle(.orange.opacity(0.35))
                    }
            }
        }
        .accessibilityLabel("Photo")
        .task(id: url) {
            if let loaded = await RemoteImageLoader.shared.image(at: url, maxPixelSize: Self.maxPixelSize) {
                image = loaded
            }
        }
    }
}
