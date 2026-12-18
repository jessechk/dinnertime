import SwiftUI

@main
struct DinnertimeApp: App {
    @State private var catalogue = Catalogue()
    @State private var timers = CookTimers()

    var body: some Scene {
        WindowGroup {
            RecipeListView()
                .environment(catalogue)
                .environment(timers)
                .tint(Color(RecipePalette.green))
                .preferredColorScheme(.dark)
        }
    }
}
