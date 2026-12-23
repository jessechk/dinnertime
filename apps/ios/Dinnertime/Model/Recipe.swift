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
    private static let leadingAmountPattern = try! NSRegularExpression(
        pattern: #"^((?:about\s+)?(?:\d+(?:[.,]\d+)?(?:\s*[-–]\s*\d+(?:[.,]\d+)?)?(?:\s+[¼½¾⅓⅔⅛⅜⅝⅞])?|[¼½¾⅓⅔⅛⅜⅝⅞])(?:\s*\([^)]+\))?(?:\s+(?:fl\.?\s*oz|cups?|tbsp|tsp|oz|lbs?|g|kg|ml|l|cloves?|cans?|jars?|pkgs?|packages?|bunche?s?|stalks?|slices?|sprigs?|pinch(?:es)?|dash(?:es)?|heads?|bags?|boxes?|bottles?|strips?|fillets?|pieces?|sheets?|ears?|links?|loaves?|sticks?)\b(?:\s*\([^)]+\))?)?)\s+(.+)$"#,
        options: [.caseInsensitive]
    )

    /// Splits "1 (16 oz) jar alfredo sauce" or "4 ½ cups water" into boldable amount and ingredient name.
    func parts(in recipe: Recipe) -> (amount: String, name: String) {
        if let index = ingredient, recipe.ingredients.indices.contains(index) {
            let name = recipe.ingredients[index].name
            if let range = display.range(of: name, options: [.anchored, .backwards, .caseInsensitive]) {
                let amount = display[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                if !amount.isEmpty {
                    return (amount, String(display[range]))
                }
            }
        }
        let ns = display as NSString
        if let match = Self.leadingAmountPattern.firstMatch(in: display, range: NSRange(location: 0, length: ns.length)) {
            let amount = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let rest = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if !amount.isEmpty && !rest.isEmpty {
                return (amount, rest)
            }
        }
        return ("", display)
    }
}
