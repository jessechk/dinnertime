import SwiftUI

/// Searchable, filterable recipe browser backed by local SQLite FTS5 (works offline).
struct RecipeListView: View {
    let title: String
    let favoritesOnly: Bool

    @Environment(Catalogue.self) private var catalogue
    @State private var path: [Recipe] = []
    @State private var recipes: [Recipe] = []
    @State private var searchText = ""
    @State private var selectedCategory: String? = nil
    @State private var maxMinutes: Int? = nil
    @State private var selectedCuisine: String? = nil

    init(title: String = "Recipes", favoritesOnly: Bool = false) {
        self.title = title
        self.favoritesOnly = favoritesOnly
    }

    private var queryKey: String {
        "\(catalogue.dataVersion)|\(favoritesOnly)|\(searchText)|\(selectedCategory ?? "")|\(maxMinutes ?? 0)|\(selectedCuisine ?? "")"
    }

    private var hasActiveFilters: Bool {
        selectedCategory != nil || maxMinutes != nil || selectedCuisine != nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    filterBar

                    if let error = catalogue.loadError, catalogue.recipeCount == 0 {
                        ContentUnavailableView("Couldn't load recipes", systemImage: "wifi.exclamationmark", description: Text(error))
                            .padding(.top, 60)
                    } else if recipes.isEmpty {
                        ContentUnavailableView(
                            favoritesOnly && searchText.isEmpty && !hasActiveFilters ? "No Saved Recipes" : "No Matching Recipes",
                            systemImage: favoritesOnly ? "bookmark" : "magnifyingglass",
                            description: Text(favoritesOnly && searchText.isEmpty && !hasActiveFilters
                                ? "Tap Save on any recipe to share it with your household here."
                                : "Try clearing a filter or searching by another ingredient.")
                        )
                        .padding(.top, 60)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 20) {
                            ForEach(recipes) { recipe in
                                NavigationLink(value: recipe) { RecipeCard(recipe: recipe) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(Color(RecipePalette.pageBackground))
            .searchable(text: $searchText, prompt: "Search recipes or ingredients")
            .navigationTitle(title)
            .navigationDestination(for: Recipe.self) { RecipeView(recipe: $0) }
            .task(id: queryKey) {
                recipes = await catalogue.queryRecipesAsync(
                    search: searchText,
                    category: selectedCategory,
                    maxMinutes: maxMinutes,
                    cuisine: selectedCuisine,
                    favoritesOnly: favoritesOnly
                )
            }
            .refreshable {
                await catalogue.syncAll()
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("All Categories") { selectedCategory = nil }
                    Button("Dinner") { selectedCategory = "Dinner" }
                    Button("Simple") { selectedCategory = "Simple" }
                } label: {
                    filterChip(selectedCategory ?? "Category", active: selectedCategory != nil)
                }

                Menu {
                    Button("Any Time") { maxMinutes = nil }
                    Button("20 mins or less") { maxMinutes = 20 }
                    Button("30 mins or less") { maxMinutes = 30 }
                    Button("45 mins or less") { maxMinutes = 45 }
                } label: {
                    filterChip(maxMinutes.map { "≤ \($0)m" } ?? "Time", active: maxMinutes != nil)
                }

                if !catalogue.cuisines.isEmpty {
                    Menu {
                        Button("All Cuisines") { selectedCuisine = nil }
                        ForEach(catalogue.cuisines, id: \.self) { cuisine in
                            Button(cuisine) { selectedCuisine = cuisine }
                        }
                    } label: {
                        filterChip(selectedCuisine ?? "Cuisine", active: selectedCuisine != nil)
                    }
                }

                if hasActiveFilters {
                    Button("Clear") {
                        selectedCategory = nil
                        maxMinutes = nil
                        selectedCuisine = nil
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(RecipePalette.bronze))
                    .padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    private func filterChip(_ title: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(active ? Color(RecipePalette.bronze) : Color(RecipePalette.chipBackground), in: .capsule)
        .foregroundStyle(active ? Color(RecipePalette.onBronze) : Color.primary)
    }
}

private struct RecipeCard: View {
    let recipe: Recipe
    @Environment(Catalogue.self) private var catalogue
    @State private var thumb: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = thumb ?? catalogue.image(for: recipe, variant: .thumb) {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                }
                .background(Color(RecipePalette.chipBackground))
                .clipShape(.rect(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    if catalogue.isFavorite(recipe.id) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.black.opacity(0.45), in: .circle)
                            .padding(8)
                    }
                }
            Text(recipe.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
            Text(recipe.timeText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .task(id: recipe.id) {
            thumb = await catalogue.loadImage(for: recipe, variant: .thumb)
        }
    }
}
