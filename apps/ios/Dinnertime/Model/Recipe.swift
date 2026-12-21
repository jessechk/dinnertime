import Foundation

/// One recipe in the catalogue format (docs/CATALOGUE-FORMAT.md). Amounts are US units at `baseServings`.
struct Recipe: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let category: String
    let description: String?
    let cuisine: String?
    let keywords: [String]?
    let dietary: Dietary?
    let timeMinutes: Int?
    let baseServings: Int
    let amountsQuality: String
    let source: String
    let ingredients: [Ingredient]
    let steps: [Step]
    let cookware: [String]?
    let nutrition: Nutrition?
    let photo: Photo?
    let photoKey: String?
    let updatedAt: String?

    static func == (a: Recipe, b: Recipe) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var timeText: String { timeMinutes.map { "\($0) mins" } ?? "–" }

    var resolvedPhotoId: String? { photoKey ?? (photo?.file != nil ? id : nil) }

    /// Words from the ingredient names that a step's text is likely to mention, for bolding (as Apple News does).
    func keywords(for step: Step) -> Set<String> {
        var words = Set<String>()
        for use in step.uses {
            guard let index = use.ingredient, ingredients.indices.contains(index) else { continue }
            let name = ingredients[index].name.lowercased()
                .components(separatedBy: ",")[0]
                .components(separatedBy: " or ")[0]
            if let last = name.split(separator: " ").last { words.insert(String(last)) }
        }
        return words
    }
}

struct Dietary: Codable, Hashable {
    let allowedTypeIds: [Int]?
    let violatedRestrictionIds: [Int]?
}

struct Ingredient: Codable, Hashable {
    let name: String
    let quantity: Double?
    let unit: String?
    let packageSize: String?
    let display: String
    let staple: Bool
}

struct Step: Codable, Hashable {
    let text: String
    let uses: [StepUse]
}

/// An ingredient a step uses, with the amount for this step. `ingredient` is nil for things
/// that aren't on the ingredient list, such as water.
struct StepUse: Codable, Hashable {
    let ingredient: Int?
    let quantity: Double?
    let unit: String?
    let display: String
}

struct Photo: Codable, Hashable {
    let file: String?
    let fullSize: Bool?
}

struct Nutrition: Codable, Hashable {
    let summary: Summary?

    struct Summary: Codable, Hashable {
        let calories: Double?
        let proteinG: Double?
        let carbsG: Double?
        let fatG: Double?
        let fiberG: Double?
        let sodiumMg: Double?
    }
}

struct RecipeNote: Codable, Identifiable, Hashable {
    let id: String
    let recipeId: String
    let authorName: String
    let body: String
    let createdAt: String
}

struct UserProfile: Codable, Hashable {
    let memberId: String
    let householdId: String
    let email: String
    let displayName: String
    let role: String
    let unitSystem: String
}

struct HouseholdMember: Codable, Identifiable, Hashable {
    let id: String
    let displayName: String
    let role: String
    let unitSystem: String
}

extension StepUse {
    /// Splits "1 (16 oz) jar Alfredo sauce" into amount and name, using the ingredient's name when known.
    func parts(in recipe: Recipe) -> (amount: String, name: String) {
        if let index = ingredient, recipe.ingredients.indices.contains(index) {
            let name = recipe.ingredients[index].name
            if display.hasSuffix(name) {
                let amount = display.dropLast(name.count).trimmingCharacters(in: .whitespaces)
                return (amount, name)
            }
        }
        return ("", display)
    }
}
