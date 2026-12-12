import SwiftUI
import UIKit

/// The sticker pops in with a spring and a light haptic, then offers what to do with it.
struct StickerRevealView: View {
    let sticker: CGImage
    let hasCats: Bool
    let onNewCat: () -> Void
    let onSeenBefore: () -> Void
    let onRetake: () -> Void
    /// Offered when the sticker is a cutout, in case the cutout is wrong; nil hides it.
    let onUseWholePhoto: (() -> Void)?

    @State private var appeared = false

    var body: some View {
        VStack(spacing: 24) {
            Text("Caught one!")
                .font(.largeTitle.bold())
                .padding(.top, 56)

            Image(decorative: sticker, scale: 1)
                .resizable()
                .scaledToFit()
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .padding(.horizontal, 32)
                .frame(maxHeight: .infinity)
                .scaleEffect(appeared ? 1 : 0.3)
                .opacity(appeared ? 1 : 0)

            VStack(spacing: 12) {
                Button("New cat", action: onNewCat)
                    .buttonStyle(CatchButtonStyle(prominent: true))
                Button("Seen before", action: onSeenBefore)
                    .buttonStyle(CatchButtonStyle(prominent: false))
                    .disabled(!hasCats)
                HStack(spacing: 28) {
                    Button("Retake", action: onRetake)
                    if let onUseWholePhoto {
                        Button("Use whole photo", action: onUseWholePhoto)
                    }
                }
                .font(.headline)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 4)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
        }
        .onAppear {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) {
                appeared = true
            }
        }
    }
}
