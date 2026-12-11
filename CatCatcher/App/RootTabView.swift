import SwiftUI

enum AppTab: Hashable, CaseIterable {
    case cats, `catch`, map
}

struct RootTabView: View {
    @State private var selection: AppTab = .cats
    @State private var isCatching = false
    /// Where to return when the catch flow is closed without saving.
    @State private var tabBeforeCatch: AppTab = .cats

    var body: some View {
        TabView(selection: $selection) {
            CatGridView()
                .tabItem { Label("Cats", systemImage: "cat.fill") }
                .tag(AppTab.cats)
            Text("Catch")
                .tabItem { Label("Catch", systemImage: "camera.fill") }
                .tag(AppTab.catch)
            MapTabView()
                .tabItem { Label("Map", systemImage: "map.fill") }
                .tag(AppTab.map)
        }
        .tint(.orange)
        .fullScreenCover(isPresented: $isCatching) {
            CatchFlowView(
                onSaved: {
                    selection = .cats
                    isCatching = false
                },
                onClose: {
                    selection = tabBeforeCatch
                    isCatching = false
                }
            )
        }
        // Tapping Catch opens the full-screen flow; the tab underneath is restored afterwards.
        .onChange(of: selection) { previous, tab in
            if tab == .catch {
                tabBeforeCatch = previous
                isCatching = true
            }
        }
    }
}

#Preview {
    RootTabView()
}
