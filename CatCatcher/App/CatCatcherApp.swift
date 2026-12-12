import SwiftData
import SwiftUI

@main
struct CatCatcherApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
                // The palette is fixed cream with dark text; never follow dark mode.
                .preferredColorScheme(.light)
        }
        .modelContainer(for: [Cat.self, Sighting.self])
    }
}
