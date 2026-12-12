import SwiftUI
import UIKit

/// Shown when camera access is denied or restricted; links to the app's Settings page.
struct CameraDeniedView: View {
    let onCancel: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "camera.fill")
                .font(.system(size: 64))
                .foregroundStyle(.orange)
            Text("Camera is off")
                .font(.title2.bold())
            Text("Cat Catcher needs the camera to photograph the cats you find. You can turn it on in Settings.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(CatchButtonStyle(prominent: true))
            Spacer()
        }
        .padding(32)
        .overlay(alignment: .topLeading) { CloseButton(action: onCancel) }
    }
}

#Preview {
    CameraDeniedView(onCancel: {})
        .fontDesign(.rounded)
}
