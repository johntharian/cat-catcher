import SwiftUI

enum AppTab: Hashable, CaseIterable {
    case cats, `catch`, map
}

struct RootTabView: View {
    @State private var selection: AppTab = .cats

    var body: some View {
        TabView(selection: $selection) {
            Text("Cats")
                .tabItem { Label("Cats", systemImage: "cat.fill") }
                .tag(AppTab.cats)
            Text("Catch")
                .tabItem { Label("Catch", systemImage: "camera.fill") }
                .tag(AppTab.catch)
            Text("Map")
                .tabItem { Label("Map", systemImage: "map.fill") }
                .tag(AppTab.map)
        }
    }
}

#Preview {
    RootTabView()
}
