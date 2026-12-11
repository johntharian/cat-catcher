import SwiftUI

/// Stands in for the mini map until the real sighting map (Task 8) lands.
struct MiniMapPlaceholder: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(Color.orange.opacity(0.08))
            .frame(height: 160)
            .overlay {
                Image(systemName: "map")
                    .font(.largeTitle)
                    .foregroundStyle(.orange.opacity(0.5))
            }
            .accessibilityLabel("Map")
    }
}
