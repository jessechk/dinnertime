import SwiftUI

@main
struct DinnertimeApp: App {
    @State private var catalogue = Catalogue()
    @State private var timers = CookTimers()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if catalogue.isSignedIn {
                    MainTabView()
                } else {
                    SignInView()
                }
            }
            .environment(catalogue)
            .environment(timers)
            .tint(Color(RecipePalette.green))
            .preferredColorScheme(.dark)
            .task(id: catalogue.isSignedIn) {
                if catalogue.isSignedIn {
                    await catalogue.syncAll()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, catalogue.isSignedIn {
                    Task { await catalogue.syncAll() }
                }
            }
        }
    }
}
