import SwiftUI

/// A plain grid of the sample recipes, just to choose one. The real catalogue screens come later.
struct RecipeListView: View {
    @Environment(Catalogue.self) private var catalogue
    @State private var path: [Recipe] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                if let error = catalogue.loadError {
                    ContentUnavailableView("No recipes", systemImage: "fork.knife", description: Text(error))
                        .padding(.top, 80)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 20) {
                    ForEach(catalogue.recipes) { recipe in
                        NavigationLink(value: recipe) { RecipeCard(recipe: recipe) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Recipes")
            .navigationDestination(for: Recipe.self) { RecipeView(recipe: $0) }
        }
        .onAppear {
            #if DEBUG
            // Screenshot shortcut: launch with `-openRecipe <id>` to go straight to a recipe.
            if path.isEmpty, let id = UserDefaults.standard.string(forKey: "openRecipe"),
               let recipe = catalogue.recipes.first(where: { $0.id == id }) { path = [recipe] }
            #endif
        }
    }
}

private struct RecipeCard: View {
    let recipe: Recipe
    @Environment(Catalogue.self) private var catalogue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = catalogue.image(for: recipe) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .background(catalogue.palette(for: recipe).hero)
                .clipShape(.rect(cornerRadius: 16))
            Text(recipe.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
            Text(recipe.timeText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
