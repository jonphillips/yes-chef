import Foundation

public extension RecipeSource {
  static func shown(in sources: [Self]) -> Self? {
    sources.min { $0.id.uuidString < $1.id.uuidString }
  }

  static func shownByRecipeID(_ sources: [Self]) -> [Recipe.ID: Self] {
    Dictionary(grouping: sources, by: \.recipeID).compactMapValues { shown(in: $0) }
  }
}
