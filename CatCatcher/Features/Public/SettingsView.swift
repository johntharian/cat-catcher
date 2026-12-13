import SwiftData
import SwiftUI

extension Notification.Name {
    /// Posted with the unblocked user's `UUID` as the object, so the map can show their cats again.
    static let publicOwnerUnblocked = Notification.Name("publicOwnerUnblocked")
}

/// Settings for the public map, reached from the gear in the Cats tab: the display name,
/// blocked people, and "Delete my public data".
struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("publicDisplayName") private var displayName = ""
    @Query(filter: #Predicate<Cat> { $0.isPublic }) private var publicCats: [Cat]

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
                lostSessionSection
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

    /// Shown once after this phone lost its sign-in: the cats shared before can't be changed now.
    @ViewBuilder
    private var lostSessionSection: some View {
        let lost = SyncEngine.shared.lostOwnerIDs
        if !lost.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your earlier shared cats can't be updated from this phone any more. Ask the app owner to remove them.")
                        .foregroundStyle(Theme.primaryText)
                    Text("Reference: \(lost.map { $0.uuidString.lowercased() }.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                        .textSelection(.enabled)
                }
                Button("OK") { SyncEngine.shared.dismissLostSessionNotice() }
                    .foregroundStyle(Theme.accentText)
            }
        }
    }

    private var nameSection: some View {
        Section {
            if displayName.isEmpty, !publicCats.isEmpty {
                // Public cats but no name (it was taken after a lost sign-in): they wait for one.
                Button {
                    editingName = true
                } label: {
                    HStack {
                        Text("Choose a display name")
                            .foregroundStyle(Theme.accentText)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                .disabled(isDeleting)
            } else if displayName.isEmpty {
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
                 ? (publicCats.isEmpty
                    ? "You pick one the first time you share a cat."
                    : "Your public cats wait for a display name before they go on the map.")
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
                    message: "Your public data was removed from the public map. This phone will finish making your cats private shortly."
                )
            } catch where PublicProfile.isUnreachable(error) {
                // The server part may be half done (e.g. photos removed but not the cats), so
                // ask for a retry: deleting again is safe and finishes the job.
                notice = Notice(
                    title: "Can't reach the public map right now",
                    message: "Couldn't finish deleting. Please try again when you're online."
                )
            } catch {
                notice = Notice(
                    title: "Couldn't finish deleting",
                    message: "Please try again."
                )
            }
        }
    }
}
