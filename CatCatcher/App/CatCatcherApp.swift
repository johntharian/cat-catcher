import SwiftData
import SwiftUI

@main
struct CatCatcherApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
                // The palette is fixed cream with dark text; never follow dark mode.
                .preferredColorScheme(.light)
                .modifier(PublicSyncHook())
        }
        // Same default store as v1; the new models and `Cat.isPublic` migrate automatically.
        .modelContainer(for: AppModels.all)
    }
}

/// Starts the public map sync with the app's container and kicks it whenever the app comes forward.
private struct PublicSyncHook: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { SyncEngine.shared.start(container: modelContext.container) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { SyncEngine.shared.kick() }
            }
    }
}
