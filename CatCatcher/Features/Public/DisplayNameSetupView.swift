import Foundation
import SwiftUI

/// Display name rules: 3–20 characters, ASCII letters, digits, `_` and `.`.
enum DisplayNameRules {
    static let hint = "3–20 letters, numbers, _ or ."

    private static let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.")

    static func isValid(_ name: String) -> Bool {
        (3...20).contains(name.count) && name.allSatisfy(allowed.contains)
    }
}

/// The person's public profile on the server.
@MainActor
enum PublicProfile {
    /// The session id the profile was last saved under. A new session (e.g. after
    /// "Delete my public data") has no profile until it is saved again.
    private static let savedForOwnerKey = "publicProfileOwnerID"
    private static let displayNameKey = "publicDisplayName"

    /// Creates or renames the server profile (signing in first if needed).
    /// Throws `PublicStoreError.displayNameTaken` when someone else has the name.
    static func save(displayName: String) async throws {
        guard let backend = PublicBackend.shared else { throw URLError(.cannotConnectToHost) }
        let owner = try await SupabasePublicStore(backend: backend).upsertProfile(displayName: displayName)
        markSaved(for: owner)
        // Cats waiting for a profile (e.g. after a lost session) can go up now.
        SyncEngine.shared.kick()
    }

    /// Remembers that the server profile exists for `owner` (the id the upsert actually used).
    static func markSaved(for owner: UUID) {
        UserDefaults.standard.set(owner.uuidString, forKey: savedForOwnerKey)
    }

    /// True when the profile is known to exist for the current session.
    static var isSavedForCurrentSession: Bool {
        guard let id = PublicBackend.shared?.currentUserID else { return false }
        return isSaved(for: id)
    }

    static func isSaved(for owner: UUID) -> Bool {
        UserDefaults.standard.string(forKey: savedForOwnerKey) == owner.uuidString
    }

    /// The session changed (the old one was lost): the profile must be saved again under the new one.
    static func forgetSavedSession() {
        UserDefaults.standard.removeObject(forKey: savedForOwnerKey)
    }

    /// The display name this phone last saved, or nil if none (or not a valid one).
    static var storedDisplayName: String? {
        let name = UserDefaults.standard.string(forKey: displayNameKey) ?? ""
        return DisplayNameRules.isValid(name) ? name : nil
    }

    /// Clears the stored display name (e.g. someone else now has it), so the next share asks again.
    static func forgetDisplayName() {
        UserDefaults.standard.removeObject(forKey: displayNameKey)
    }

    /// True when the server could not be reached at all, as opposed to answering with an error.
    static func isUnreachable(_ error: any Error) -> Bool {
        error is URLError || (error as NSError).domain == NSURLErrorDomain
    }

    /// Forgets everything this phone keeps about the public profile: the display name, the
    /// accepted community rules and the session the profile was saved under. Used after
    /// "Delete my public data", so the next share starts the gate from the beginning.
    static func forgetLocally() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: displayNameKey)
        defaults.removeObject(forKey: "acceptedCommunityRules")
        defaults.removeObject(forKey: savedForOwnerKey)
    }

    static func availability(of displayName: String) async throws -> Bool {
        guard let store = SupabasePublicStore.shared else { return true }
        return try await store.displayNameAvailable(displayName)
    }
}

/// Picks the name others see as "Caught by @name", checks it is free, and saves the server
/// profile. The name is stored in `@AppStorage("publicDisplayName")` only once the server has it.
struct DisplayNameSetupView: View {
    /// A message to show at first, e.g. "That name is taken" when a stored name was rejected.
    var initialMessage: String?
    let onSaved: () -> Void
    /// Called with the message shown when saving failed for any reason but a taken name
    /// (offline, or the server refused).
    let onFailed: (String) -> Void

    @AppStorage("publicDisplayName") private var storedName = ""
    @State private var name = ""
    @State private var availability: Availability = .unknown
    @State private var message: String?
    /// The name `message` is about; editing away from it clears the message.
    @State private var messageName = ""
    @State private var isSaving = false
    @FocusState private var focused: Bool

    private enum Availability { case unknown, checking, available, taken }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { DisplayNameRules.isValid(trimmed) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 44))
                    .foregroundStyle(.orange)
                    .padding(.top, 12)
                Text("Pick a display name")
                    .font(.title.bold())
                Text("Others see “Caught by @\(isValid ? trimmed : "name")” on cats you share.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)

                HStack(spacing: 2) {
                    Text("@")
                        .font(.title3.bold())
                        .foregroundStyle(Theme.tertiaryText)
                    TextField("name", text: $name)
                        .font(.title3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .submitLabel(.continue)
                        .focused($focused)
                        .onSubmit(save)
                    statusIcon
                }
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 16))

                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(statusIsProblem ? Theme.accentText : Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)

                Button(isSaving ? "Saving…" : "Continue", action: save)
                    .buttonStyle(CatchButtonStyle(prominent: true))
                    .disabled(!isValid || availability == .taken || isSaving)
                    .padding(.top, 4)
            }
            .padding(24)
        }
        .onAppear {
            if name.isEmpty { name = storedName }
            if let initialMessage {
                show(initialMessage, taken: true)
            }
            focused = true
        }
        .onChange(of: name) { _, _ in
            guard trimmed != messageName || message == nil else { return }
            message = nil
            availability = .unknown
        }
        .task(id: trimmed) { await checkAvailability(of: trimmed) }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch availability {
        case .checking: ProgressView().controlSize(.small)
        case .available: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .taken: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.accentText)
        case .unknown: EmptyView()
        }
    }

    private var statusText: String {
        if let message { return message }
        if !trimmed.isEmpty, !isValid { return DisplayNameRules.hint }
        switch availability {
        case .taken: return "That name is taken"
        case .available: return "That name is free"
        default: return DisplayNameRules.hint
        }
    }

    private var statusIsProblem: Bool {
        message != nil || availability == .taken || (!trimmed.isEmpty && !isValid)
    }

    private func checkAvailability(of candidate: String) async {
        guard DisplayNameRules.isValid(candidate), message == nil else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        availability = .checking
        let free = try? await PublicProfile.availability(of: candidate)
        guard !Task.isCancelled, candidate == trimmed else { return }
        // A failed check doesn't block: the save below has the final word.
        availability = switch free {
        case true?: .available
        case false?: .taken
        case nil: .unknown
        }
    }

    private func save() {
        let candidate = trimmed
        guard DisplayNameRules.isValid(candidate), availability != .taken, !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await PublicProfile.save(displayName: candidate)
                storedName = candidate
                onSaved()
            } catch PublicStoreError.displayNameTaken {
                // Someone took it between the check and the save.
                show("That name is taken", taken: true)
            } catch where PublicProfile.isUnreachable(error) {
                show("Can't reach the public map right now")
                onFailed("Can't reach the public map right now.")
            } catch {
                show("Couldn't save the name. Please try again.")
                onFailed("Couldn't set up sharing.")
            }
        }
    }

    private func show(_ text: String, taken: Bool = false) {
        message = text
        messageName = trimmed
        if taken { availability = .taken }
    }
}
