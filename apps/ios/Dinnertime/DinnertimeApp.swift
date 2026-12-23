import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@main
struct DinnertimeApp: App {
    @State private var catalogue = Catalogue()
    @State private var timers = CookTimers()
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .auto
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
            .tint(Color(RecipePalette.bronze))
            .preferredColorScheme(appearanceMode.colorScheme)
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
