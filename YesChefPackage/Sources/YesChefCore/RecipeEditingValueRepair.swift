import SQLiteData

extension RecipeRepository {
  struct EditingValueRepairAudit {
    var ratings = 0
    var totals = 0
  }

  /// No screen sets or clears a rating or edits a saved total. Remove this pass when a rating
  /// control is added: an empty rating will then be a choice.
  static func restoreValuesLostToEditing(in db: Database) throws -> EditingValueRepairAudit {
    var audit = EditingValueRepairAudit()
    for recipe in try Recipe.fetchAll(db) {
      guard let data = recipe.originalSnapshot,
        let snapshot = try? RecipeBundleCoding.decodeSnapshot(data).recipe,
        snapshot.id == recipe.id
      else { continue }
      if recipe.rating == nil, let rating = snapshot.rating {
        try Recipe.find(recipe.id).update { $0.rating = #bind(rating) }.execute(db)
        audit.ratings += 1
      }
      let sum = (recipe.prepTimeMinutes ?? 0) + (recipe.cookTimeMinutes ?? 0)
      if (recipe.totalTimeMinutes ?? 0) == sum,
        recipe.prepTimeMinutes == snapshot.prepTimeMinutes,
        recipe.cookTimeMinutes == snapshot.cookTimeMinutes,
        let total = snapshot.totalTimeMinutes, total > 0, total != recipe.totalTimeMinutes
      {
        try Recipe.find(recipe.id).update { $0.totalTimeMinutes = #bind(total) }.execute(db)
        audit.totals += 1
      }
    }
    return audit
  }
}
