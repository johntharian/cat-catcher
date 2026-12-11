import AVFoundation
import CoreLocation
import SwiftUI
import UIKit

/// The camera step: shows the system camera (or, when it can't, an explanation) and
/// hands back an upright, downscaled photo together with the location fix that was
/// started when this screen appeared.
struct CameraScreen: View {
    let locationProvider: LocationProvider
    let onCapture: (CGImage, CLLocation?) -> Void
    let onCancel: () -> Void

    @State private var locationFix: Task<CLLocation?, Never>?
    @State private var isPreparing = false

    var body: some View {
        content
            .onAppear(perform: startLocationFix)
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

    /// Starts now, so the fix is usually ready by the time the shutter is pressed.
    private func startLocationFix() {
        locationProvider.requestPermissionIfNeeded()
        locationFix?.cancel()
        locationFix = Task { await locationProvider.currentLocation() }
    }

    private func handle(_ image: UIImage) {
        isPreparing = true
        let fix = locationFix
        Task {
            async let upright = Task.detached(priority: .userInitiated) { uprightImage(from: image) }.value
            let location = await fix?.value
            guard let photo = await upright else {
                isPreparing = false
                return
            }
            onCapture(photo, location)
        }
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
                .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
            #endif
            Spacer()
        }
        .padding(32)
        .overlay(alignment: .topLeading) { CloseButton(action: onCancel) }
    }
}
