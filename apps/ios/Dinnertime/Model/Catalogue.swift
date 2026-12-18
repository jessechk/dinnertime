import SwiftUI
import UIKit

/// Proof of concept: recipes and photos bundled in the app (SampleData/, built by tools/poc/build_sample.py).
/// Later this becomes a local cache of the recipes on the server.
@Observable
final class Catalogue {
    let recipes: [Recipe]
    let loadError: String?

    @ObservationIgnored private var images: [String: UIImage] = [:]
    @ObservationIgnored private var palettes: [String: RecipePalette] = [:]

    init() {
        guard let url = Catalogue.resource("recipes", "json") else {
            recipes = []
            loadError = "No sample recipes in the app. Run tools/poc/build_sample.py, then build again."
            return
        }
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            recipes = try decoder.decode([Recipe].self, from: Data(contentsOf: url))
            loadError = nil
        } catch {
            recipes = []
            loadError = "Couldn't read the sample recipes: \(error)"
        }
    }

    func image(for recipe: Recipe) -> UIImage? {
        if let cached = images[recipe.id] { return cached }
        guard let url = Catalogue.resource(recipe.id, "jpg"), let image = UIImage(contentsOfFile: url.path) else { return nil }
        images[recipe.id] = image
        return image
    }

    /// Colours taken from the recipe's photo, worked out once and remembered.
    func palette(for recipe: Recipe) -> RecipePalette {
        if let cached = palettes[recipe.id] { return cached }
        let palette = image(for: recipe).map(PaletteExtractor.palette(for:)) ?? .fallback
        palettes[recipe.id] = palette
        return palette
    }

    /// Xcode may copy SampleData flat or keep its folders, so look in both places.
    private static func resource(_ name: String, _ ext: String) -> URL? {
        for dir in [nil, "photos", "SampleData", "SampleData/photos"] {
            if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: dir) { return url }
        }
        return nil
    }
}
