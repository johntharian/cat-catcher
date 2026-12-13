import CoreLocation
import MapKit
import SwiftUI

/// What sharing a cat would show: its stickers and the spot of its latest located sighting.
struct PublicSharePreview {
    enum Sticker {
        /// A stored sticker file (a saved sighting).
        case file(String)
        /// A sticker not saved yet (the catch flow).
        case image(CGImage)
    }

    var stickers: [Sticker]
    /// The exact local coordinate; only its blurred cell is drawn. Nil hides the map.
    var coordinate: CLLocationCoordinate2D?
}

/// The last step before a cat goes public: its stickers, the blurred area strangers will see,
/// and Share / Cancel. Only Share makes the cat public.
struct ShareConfirmSheet: View {
    let preview: PublicSharePreview
    let onShare: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Show on public map?")
                    .font(.title.bold())
                    .padding(.top, 8)

                stickers

                if let coordinate = preview.coordinate {
                    BlurredAreaMap(blurred: LocationBlur.blurred(coordinate))
                        .frame(height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .accessibilityLabel("Map of the rough area others will see")
                }

                Text("Anyone using Cat Catcher can see this cat, its photos, and roughly where it was seen.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 12) {
                    Button("Share", action: onShare)
                        .buttonStyle(CatchButtonStyle(prominent: true))
                    Button("Cancel", action: onCancel)
                        .buttonStyle(CatchButtonStyle(prominent: false))
                }
                .padding(.top, 4)
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private var stickers: some View {
        // A few stickers sit centred; more scroll sideways.
        if preview.stickers.count <= 3 {
            stickerRow
        } else {
            ScrollView(.horizontal, showsIndicators: false) { stickerRow }
        }
    }

    private var stickerRow: some View {
        HStack(spacing: 12) {
            ForEach(Array(preview.stickers.enumerated()), id: \.offset) { _, sticker in
                Group {
                    switch sticker {
                    case .file(let name):
                        StickerImageView(filename: name, maxPixelSize: 288)
                    case .image(let image):
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                    }
                }
                .frame(width: 96, height: 96)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preview.stickers.count == 1 ? "1 sticker" : "\(preview.stickers.count) stickers")
    }
}

/// A still map of the ~300 m cell around a blurred spot.
private struct BlurredAreaMap: View {
    let blurred: CLLocationCoordinate2D

    var body: some View {
        Map(
            initialPosition: .region(MKCoordinateRegion(center: blurred, latitudinalMeters: 900, longitudinalMeters: 900)),
            interactionModes: []
        ) {
            MapCircle(center: blurred, radius: 150)
                .foregroundStyle(.orange.opacity(0.25))
                .stroke(.orange, lineWidth: 2)
        }
    }
}
