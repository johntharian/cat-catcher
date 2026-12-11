import CoreLocation
import SwiftData
import SwiftUI

/// The full-screen catch flow: camera → sticker → new cat or seen before.
struct CatchFlowView: View {
    let onSaved: () -> Void
    let onClose: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var model: CatchFlowModel?
    @StateObject private var locationProvider = LocationProvider()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 1.0, green: 0.94, blue: 0.87), Color(red: 0.95, green: 0.97, blue: 0.93)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            if let model {
                content(for: model)
                    .onChange(of: model.step) { _, step in
                        if step == .saved { onSaved() }
                    }
            }
        }
        .fontDesign(.rounded)
        .tint(.orange)
        .onAppear {
            guard model == nil else { return }
            model = CatchFlowModel(
                stickerMaker: StickerMaker(),
                repository: CatRepository(context: modelContext, images: ImageStore.shared),
                placeName: { await PlaceNamer.placeName(for: $0) }
            )
        }
    }

    @ViewBuilder
    private func content(for model: CatchFlowModel) -> some View {
        switch model.step {
        case .camera:
            CameraScreen(
                locationProvider: locationProvider,
                onCapture: { photo, location in
                    Task { await model.photoTaken(photo, at: location) }
                },
                onCancel: onClose
            )
        case .processing:
            CatchProcessingView(message: "Lifting the cat out…")
        case .reveal:
            if let sticker = model.sticker {
                StickerRevealView(
                    sticker: sticker,
                    hasCats: !model.rankedCats().isEmpty,
                    onNewCat: { model.chooseAssign(.newCat) },
                    onSeenBefore: { model.chooseAssign(.seenBefore) },
                    onRetake: model.retake,
                    onUseWholePhoto: model.isCutout ? { model.useWholePhoto() } : nil
                )
                // Pop the new sticker in again after switching to the whole photo.
                .id(model.isCutout)
                .overlay(alignment: .topLeading) { CloseButton(action: onClose) }
            }
        case .noSubject:
            NoSubjectView(onRetake: model.retake, onUseWholePhoto: model.useWholePhoto)
                .overlay(alignment: .topLeading) { CloseButton(action: onClose) }
        case .assign:
            AssignCatView(model: model, images: ImageStore.shared)
                .overlay(alignment: .topLeading) {
                    // Closing mid-save would dismiss the flow while the save still lands.
                    CloseButton(action: onClose)
                        .disabled(model.isSaving)
                }
        case .saved:
            CatchProcessingView(message: "Saved!")
        }
    }
}

/// Vision couldn't find a subject: retake, or keep the whole photo as the sticker.
private struct NoSubjectView: View {
    let onRetake: () -> Void
    let onUseWholePhoto: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "questionmark.circle")
                .font(.system(size: 64))
                .foregroundStyle(.orange)
            Text("Couldn't find the cat")
                .font(.title2.bold())
            Text("Try again, or keep the whole photo as the sticker.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            VStack(spacing: 12) {
                Button("Retake", action: onRetake)
                    .buttonStyle(CatchButtonStyle(prominent: true))
                Button("Use whole photo", action: onUseWholePhoto)
                    .buttonStyle(CatchButtonStyle(prominent: false))
            }
        }
        .padding(32)
    }
}

/// A friendly spinner with a message.
struct CatchProcessingView: View {
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text(message)
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The round "×" that closes the catch flow.
struct CloseButton: View {
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.title3.bold())
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel("Close")
        .padding(.leading, 12)
        .padding(.top, 8)
    }
}

/// Big rounded buttons: filled orange when prominent, soft outline otherwise.
struct CatchButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(prominent ? Color.white : Color.orange)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(prominent ? Color.orange : Color.orange.opacity(0.14))
            )
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
