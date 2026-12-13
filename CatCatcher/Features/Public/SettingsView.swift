import SwiftData
import SwiftUI

extension Notification.Name {
    /// Posted with the unblocked user's `UUID` as the object, so the map can show their cats again.
    static let publicOwnerUnblocked = Notification.Name("publicOwnerUnblocked")
}

/// "Delete my public data": removes everything this person has on the public map server, then
/// makes every local cat private again. Local cats and sightings are never deleted.
@MainActor
enum PublicDataDeletion {
    enum Failure: Error {
        /// The server delete worked but this phone couldn't save its own changes.
        case localSaveFailed(any Error)
    }

    /// The sync engine is suspended for the whole delete so it can't re-upload a cat or write
    /// records halfway through. The server goes first, while the session and records still
    /// exist: if it fails, nothing on this phone changes and the engine carries on as before.
    /// Only after it succeeds are the cats made private, the records dropped and the profile
    /// forgotten. With no public cats left, the resumed engine creates no new session.
    ///
    /// Without a session (never shared or viewed) there's nothing on the server, so no session
    /// is created and only this phone's flags are cleared.
    static func run(in context: ModelContext, store: (any PublicStore)?) async throws {
        let engine = SyncEngine.shared
        await engine.suspend()
        do {
            try await store?.deleteMyData()
        } catch {
            engine.resume()
            throw error
        }
        do {
            try forgetLocally(in: context)
        } catch {
            // Left suspended: resuming with cats still public would upload them again under a
            // new session. Trying again finishes the local part (the server part is a no-op now).
            throw Failure.localSaveFailed(error)
        }
        engine.resume()
    }

    private static func forgetLocally(in context: ModelContext) throws {
        do {
            for cat in try context.fetch(FetchDescriptor<Cat>(predicate: #Predicate { $0.isPublic })) {
                cat.isPublic = false
            }
            for record in try context.fetch(FetchDescriptor<RemoteCatRecord>()) {
                context.delete(record)
            }
            for record in try context.fetch(FetchDescriptor<RemoteSightingRecord>()) {
                context.delete(record)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        PublicProfile.forgetLocally()
    }
}

/// Settings for the public map, reached from the gear in the Cats tab: the display name,
/// blocked people, and "Delete my public data".
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("publicDisplayName") private var displayName = ""

    @State private var blocked: [BlockedUser] = []
    @State private var blockedState: BlockedState = .loading
    @State private var unblocking: Set<UUID> = []
    @State private var editingName = false
    @State private var confirmingDelete = false
    @State private var isDeleting = false
    @State private var notice: Notice?

    private enum BlockedState { case loading, loaded, unreachable }

    private struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var body: some View {
        NavigationStack {
            List {
                nameSection
                blockedSection
                deleteSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(isDeleting)
                }
            }
            .navigationDestination(isPresented: $editingName) {
                DisplayNameSetupView(initialMessage: nil, onSaved: { editingName = false }, onFailed: { _ in })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.cream.ignoresSafeArea())
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
        .interactiveDismissDisabled(isDeleting)
        .task { await loadBlocked() }
        .confirmationDialog("Delete my public data?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete my public data", role: .destructive) { deleteMyData() }
        } message: {
            Text("This removes your display name, your public cats and their photos, and your reports and blocks from the public map. Your cats stay on this phone and become private.")
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    // MARK: - Sections

    private var nameSection: some View {
        Section {
            if displayName.isEmpty {
                Text("Not set yet")
                    .foregroundStyle(Theme.secondaryText)
            } else {
                Button {
                    editingName = true
                } label: {
                    HStack {
                        Text("@\(displayName)")
                            .foregroundStyle(Theme.primaryText)
                        Spacer()
                        Text("Edit")
                            .foregroundStyle(Theme.accentText)
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .disabled(isDeleting)
            }
        } header: {
            Text("Display name")
        } footer: {
            Text(displayName.isEmpty
                 ? "You pick one the first time you share a cat."
                 : "Others see “Caught by @\(displayName)” on cats you share.")
        }
    }

    private var blockedSection: some View {
        Section("Blocked") {
            switch blockedState {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .unreachable:
                HStack {
                    Text("Can't reach the public map right now")
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    Button("Retry") { Task { await loadBlocked() } }
                        .buttonStyle(.borderless)
                }
            case .loaded where blocked.isEmpty:
                Text("No one blocked")
                    .foregroundStyle(Theme.secondaryText)
            case .loaded:
                ForEach(blocked) { user in
                    HStack {
                        Text(user.displayName.map { "@\($0)" } ?? "Someone")
                            .foregroundStyle(Theme.primaryText)
                        Spacer()
                        if unblocking.contains(user.userID) {
                            ProgressView()
                        } else {
                            Button("Unblock") { unblock(user) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                }
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                HStack {
                    Text(isDeleting ? "Deleting…" : "Delete my public data")
                    if isDeleting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isDeleting)
        } footer: {
            Text("Removes your public cats, photos, display name, reports and blocks from the public map. Your cats stay on this phone.\n\nDeleting the app also loses your public cats' link to this phone.")
        }
    }

    // MARK: - Actions

    private func loadBlocked() async {
        // No session means nothing was ever shared or viewed: no one can be blocked, and
        // asking the server would create a session just for this.
        guard PublicBackend.shared?.currentUserID != nil, let store = SupabasePublicStore.shared else {
            blocked = []
            blockedState = .loaded
            return
        }
        blockedState = .loading
        do {
            blocked = try await store.blockedUsers()
            blockedState = .loaded
        } catch {
            blockedState = .unreachable
        }
    }

    private func unblock(_ user: BlockedUser) {
        guard let store = SupabasePublicStore.shared else { return }
        unblocking.insert(user.userID)
        Task {
            defer { unblocking.remove(user.userID) }
            do {
                try await store.unblock(userID: user.userID)
                blocked.removeAll { $0.userID == user.userID }
                NotificationCenter.default.post(name: .publicOwnerUnblocked, object: user.userID)
            } catch {
                notice = Notice(
                    title: PublicProfile.isUnreachable(error) ? "Can't reach the public map right now" : "Couldn't unblock",
                    message: "Please try again later."
                )
            }
        }
    }

    private func deleteMyData() {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                try await PublicDataDeletion.run(in: modelContext, store: SupabasePublicStore.shared)
                blocked = []
                blockedState = .loaded
                editingName = false
                notice = Notice(
                    title: "Your public data was deleted",
                    message: "Your cats are still on this phone, now private."
                )
            } catch PublicDataDeletion.Failure.localSaveFailed {
                notice = Notice(
                    title: "Couldn't finish deleting",
                    message: "Your public data was removed from the public map, but this phone couldn't update your cats. Please try again."
                )
            } catch where PublicProfile.isUnreachable(error) {
                notice = Notice(
                    title: "Can't reach the public map right now",
                    message: "Nothing was changed on this phone. Please try again when you're online."
                )
            } catch {
                notice = Notice(
                    title: "Couldn't delete your public data",
                    message: "Nothing was changed on this phone. Please try again later."
                )
            }
        }
    }
}
