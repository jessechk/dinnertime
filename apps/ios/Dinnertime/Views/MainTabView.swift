import SwiftUI

/// Main 4-tab navigation in the requested order: Meal Plan, Groceries, Favorites, Settings.
struct MainTabView: View {
    @Environment(Catalogue.self) private var catalogue

    var body: some View {
        TabView {
            Tab("Meal Plan", systemImage: "calendar") {
                // Stage 3: browse/search all 2,476 recipes here; Stage 4 adds the Mon-Sun calendar on top.
                RecipeListView(title: "Meal Plan", favoritesOnly: false)
            }

            Tab("Groceries", systemImage: "cart") {
                NavigationStack {
                    ContentUnavailableView(
                        "Groceries Coming in Stage 4",
                        systemImage: "cart",
                        description: Text("Once you build a weekly meal plan, your combined grocery list grouped by aisle will appear here.")
                    )
                    .navigationTitle("Groceries")
                }
            }

            Tab("Favorites", systemImage: "heart.fill") {
                RecipeListView(title: "Favorites", favoritesOnly: true)
            }

            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .overlay {
            if let status = catalogue.syncStatus, catalogue.recipeCount == 0 {
                ZStack {
                    Color.black.opacity(0.85).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView().scaleEffect(1.3)
                        Text(status)
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                    .padding(28)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 20))
                }
            }
        }
    }
}
