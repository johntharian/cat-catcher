import AVFoundation
import CoreLocation
import SwiftUI
import UIKit

/// The camera step: shows the system camera (or, when it can't, an explanation) and
/// hands back an upright, downscaled photo together with a location fix. An early fix starts
/// when this screen appears, or once the location prompt is answered, so its 5 s timeout
/// never includes the permission prompt. At the shutter, a missing or stale early fix is
/// replaced by a fresh one (see `locationAtShutter`).
struct CameraScreen: View {
    @ObservedObject var locationProvider: LocationProvider
    let onCapture: (CGImage, CLLocation?) -> Void
    let onCancel: () -> Void

    @State private var locationFix: Task<CLLocation?, Never>?
    @State private var isPreparing = false

    var body: some View {
        content
            .onAppear {
                locationProvider.requestPermissionIfNeeded()
                startLocationFixIfDecided()
            }
            .onChange(of: locationProvider.authorization) { _, _ in
                startLocationFixIfDecided()
            }
    }

    @ViewBuilder
    private var content: some View {
        if isPreparing {
            CatchProcessingView(message: "Catching…")
        } else if !Self.canUseCamera {
            NoCameraView(onImage: handle, onCancel: onCancel)
        } else if Self.isCameraDenied {
            CameraDeniedView(onCancel: onCancel)
        } else {
            CameraPicker(onImage: handle, onCancel: onCancel)
                .ignoresSafeArea()
        }
    }

    /// False without a camera. DEBUG simulator builds also skip it: Xcode 26 simulators
    /// report a camera but it has no feed, so nothing can be captured.
    private static var canUseCamera: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return false
        #else
        return UIImagePickerController.isSourceTypeAvailable(.camera)
        #endif
    }

    private static var isCameraDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    /// Starts the fix early, so it's usually ready when the shutter is pressed, but only
    /// once the user has answered the location prompt.
    private func startLocationFixIfDecided() {
        guard locationProvider.authorization != .notDetermined else { return }
        locationFix?.cancel()
        locationFix = Task { await locationProvider.currentLocation() }
    }

    private func handle(_ image: UIImage) {
        isPreparing = true
        let earlyFix = locationFix
        Task {
            async let upright = Task.detached(priority: .userInitiated) { uprightImage(from: image) }.value
            let location = await locationAtShutter(earlyFix: earlyFix)
            guard let photo = await upright else {
                isPreparing = false
                return
            }
            onCapture(photo, location)
        }
    }

    /// Where the photo was taken. The early fix can be nil (cold GPS timed out before the
    /// shutter, or the photo beat the location prompt) or minutes old if the camera stayed
    /// open, so: use it only if it's at most 30 s old; else take a recent system location;
    /// else a fresh fix; else a system location up to 60 s old. The whole wait is bounded to
    /// about 5 s: the fresh fix only gets what's left after waiting on the early one.
    private func locationAtShutter(earlyFix: Task<CLLocation?, Never>?) async -> CLLocation? {
        let deadline = ContinuousClock.now + .seconds(5)
        if let early = await earlyFix?.value, early.isRecent(within: 30) { return early }
        if let recent = locationProvider.recentLocation(maxAge: 30) { return recent }
        let remaining = deadline - ContinuousClock.now
        if remaining >= .seconds(1),
           let fresh = await locationProvider.currentLocation(timeout: remaining) {
            return fresh
        }
        return locationProvider.recentLocation(maxAge: 60)
    }
}

/// The system camera (`UIImagePickerController` with `.camera`).
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: CameraPicker

        init(parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            } else {
                parent.onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

/// Shown when the camera can't be used (e.g. the simulator). DEBUG builds offer a bundled sample cat.
private struct NoCameraView: View {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 64))
                .foregroundStyle(.orange)
            Text("No camera here")
                .font(.title2.bold())
            #if DEBUG
            Text("This device has no camera. Try the flow with a sample cat instead.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button("Use sample cat") {
                if let url = Bundle.main.url(forResource: "SampleCat", withExtension: "jpg"),
                   let image = UIImage(contentsOfFile: url.path) {
                    onImage(image)
                }
            }
            .buttonStyle(CatchButtonStyle(prominent: true))
            #else
            Text("Cat Catcher needs a camera to catch cats.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            #endif
            Spacer()
        }
        .padding(32)
        .overlay(alignment: .topLeading) { CloseButton(action: onCancel) }
    }
}
