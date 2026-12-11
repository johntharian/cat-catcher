import SwiftData
import SwiftUI

@main
struct CatCatcherApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(for: [Cat.self, Sighting.self])
    }
}
