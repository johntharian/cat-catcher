import SwiftData
import SwiftUI

/// The "Show on public map" switch, hidden entirely when the public map isn't configured.
///
/// Turning it on runs the share gate: community rules (once) → display name and server
/// profile → `ShareConfirmSheet`. Only Share there turns it on; any cancel leaves it off.
/// - `PublicToggle(cat:)` (cat profile) sets `cat.isPublic`, saves, kicks the sync, and shows
///   the sync status. Turning it off asks "Remove from public map?" first.
/// - `PublicToggle(makePublic:preview:confirmsLater:)` (catch flow) only sets the binding; the
///   catch flow applies it after the local save. With `confirmsLater` (Seen before, where the cat
///   isn't known yet) the gate stops after the profile and the caller shows `ShareConfirmSheet`
///   for the picked cat before saving.
struct PublicToggle: View {
    private enum Mode {
        case cat(Cat)
        case catchFlow(makePublic: Binding<Bool>, preview: () -> PublicSharePreview, confirmsLater: Bool)
    }

    private let mode: Mode

    init(cat: Cat) {
        mode = .cat(cat)
    }

    init(makePublic: Binding<Bool>, confirmsLater: Bool = false, preview: @escaping () -> PublicSharePreview) {
        mode = .catchFlow(makePublic: makePublic, preview: preview, confirmsLater: confirmsLater)
    }

    @Environment(\.modelContext) private var modelContext
    @State private var isGating = false
    @State private var confirmingRemove = false
    /// Shown under the switch after the gate couldn't save the profile.
    @State private var note: String?
    @State private var errorMessage: String?

    var body: some View {
        if PublicBackend.isConfigured {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { isOn || isGating }, set: { $0 ? turnOn() : turnOff() })) {
                // An HStack, not a Label: List rows restyle a Label's icon to the text colour.
                HStack(spacing: 12) {
                    Image(systemName: "globe.europe.africa.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("Show on public map")
                        .foregroundStyle(Theme.primaryText)
                }
            }
            .tint(.orange)
            if let line = statusLine {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .transition(.opacity)
            }
        }
        .animation(.default, value: statusLine)
        .sheet(isPresented: $isGating) {
            ShareGateView(
                preview: makePreview(),
                confirmsLater: confirmsLater,
                onShare: share,
                onFailed: { note = failureNote($0) }
            )
        }
        .confirmationDialog("Remove from public map?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { setCatPublic(false) }
        } message: {
            Text("Its photos and sightings are taken off the public map. Nothing is deleted from your phone.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var confirmsLater: Bool {
        if case .catchFlow(_, _, true) = mode { true } else { false }
    }

    private var isOn: Bool {
        switch mode {
        case .cat(let cat): cat.isPublic
        case .catchFlow(let makePublic, _, _): makePublic.wrappedValue
        }
    }

    private var statusLine: String? {
        guard case .cat(let cat) = mode, cat.isPublic else { return isOn ? nil : note }
        switch SyncEngine.shared.status[cat.id] {
        case .synced: return "On the public map"
        case .failed: return "Not shared yet. Will retry."
        case .pending, nil: return "Sharing…"
        }
    }

    /// Shown under the switch if the gate is then left: in the catch flow the cat is saved private.
    private func failureNote(_ problem: String) -> String {
        switch mode {
        case .cat: problem
        case .catchFlow: "\(problem) This cat will be saved privately."
        }
    }

    private func turnOn() {
        guard !isOn, !isGating else { return }
        note = nil
        isGating = true
    }

    private func turnOff() {
        switch mode {
        case .cat(let cat):
            if cat.isPublic { confirmingRemove = true }
        case .catchFlow(let makePublic, _, _):
            // Nothing has been shared yet, so there is nothing to confirm.
            makePublic.wrappedValue = false
        }
    }

    /// The Share button in the confirm sheet: the only path that turns sharing on.
    private func share() {
        note = nil
        switch mode {
        case .cat: setCatPublic(true)
        case .catchFlow(let makePublic, _, _): makePublic.wrappedValue = true
        }
        isGating = false
    }

    private func setCatPublic(_ value: Bool) {
        guard case .cat(let cat) = mode, cat.isPublic != value, !cat.isDeleted else { return }
        let context = cat.modelContext ?? modelContext
        cat.isPublic = value
        do {
            try context.save()
        } catch {
            cat.isPublic = !value
            errorMessage = error.localizedDescription
            return
        }
        SyncEngine.shared.kick()
    }

    private func makePreview() -> PublicSharePreview {
        switch mode {
        case .cat(let cat):
            let newestFirst = cat.sightings.sorted { $0.capturedAt > $1.capturedAt }
            return PublicSharePreview(
                stickers: newestFirst.map { .file($0.stickerFilename) },
                coordinate: newestFirst.lazy.compactMap(\.coordinate).first
            )
        case .catchFlow(_, let preview, _):
            return preview()
        }
    }
}

/// The share gate, in one sheet: rules (once) → display name / server profile → confirm.
/// Dismissing it any way but Share leaves the cat private.
private struct ShareGateView: View {
    let preview: PublicSharePreview
    /// Ends the gate once the profile is saved, without the confirm step (the caller confirms later).
    let confirmsLater: Bool
    let onShare: () -> Void
    /// Called with a short problem when the server profile couldn't be saved.
    let onFailed: (String) -> Void

    private enum Stage: Equatable {
        case start
        case rules
        case name(message: String?)
        case savingProfile
        case problem(String)
        case confirm
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage("acceptedCommunityRules") private var acceptedRules = false
    @AppStorage("publicDisplayName") private var displayName = ""
    @State private var stage: Stage = .start

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .start, .savingProfile:
                    ProgressView()
                        .controlSize(.large)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .rules:
                    CommunityRulesView {
                        acceptedRules = true
                        advance()
                    }
                case .name(let message):
                    DisplayNameSetupView(
                        initialMessage: message,
                        onSaved: reachConfirm,
                        onFailed: onFailed
                    )
                case .problem(let text):
                    ProblemView(text: text, onClose: { dismiss() })
                case .confirm:
                    ShareConfirmSheet(preview: preview, onShare: onShare, onCancel: { dismiss() })
                }
            }
            .transition(.opacity)
            .animation(.default, value: stage)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.cream.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if stage != .confirm {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
        .task {
            if stage == .start { advance() }
        }
    }

    private func reachConfirm() {
        if confirmsLater { onShare() } else { stage = .confirm }
    }

    private func advance() {
        if !acceptedRules {
            stage = .rules
        } else if !DisplayNameRules.isValid(displayName) {
            stage = .name(message: nil)
        } else {
            stage = .savingProfile
            Task { await saveStoredProfile() }
        }
    }

    /// The server rejects public cats without a profile, and this session may not have one yet
    /// (e.g. a fresh session), so the stored name is saved again before confirming. Idempotent.
    private func saveStoredProfile() async {
        do {
            try await PublicProfile.save(displayName: displayName)
            reachConfirm()
        } catch PublicStoreError.displayNameTaken {
            stage = .name(message: "That name is taken")
        } catch where PublicProfile.isUnreachable(error) {
            if PublicProfile.isSavedForCurrentSession {
                // The profile already exists for this session; the share waits in the sync queue.
                reachConfirm()
            } else {
                onFailed("Can't reach the public map right now.")
                stage = .problem("Can't reach the public map right now")
            }
        } catch {
            onFailed("Couldn't set up sharing.")
            stage = .problem("Couldn't set up sharing. Please try again later.")
        }
    }
}

/// The gate couldn't continue: a short message and Close.
private struct ProblemView: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.icloud.fill")
                .font(.system(size: 52))
                .foregroundStyle(.orange)
            Text(text)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.primaryText)
            Spacer()
            Button("Close", action: onClose)
                .buttonStyle(CatchButtonStyle(prominent: false))
        }
        .padding(24)
    }
}
