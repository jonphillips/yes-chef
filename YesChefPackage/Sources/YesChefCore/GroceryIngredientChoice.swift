import Foundation
import SQLiteData

public struct GroceryIngredientChoice: Identifiable, Equatable, Sendable {
  public enum Source: Equatable, Sendable {
    case recipe(Recipe, IngredientSection)
    case note(NoteIngredientParent, title: String)
  }

  public var source: Source
  public var line: GroceryIngredientLine

  public init(recipe: Recipe, section: IngredientSection, line: IngredientLine) {
    self.source = .recipe(recipe, section)
    self.line = GroceryIngredientLine(line)
  }

  init(parent: NoteIngredientParent, title: String, line: GroceryIngredientLine) {
    self.source = .note(parent, title: title)
    self.line = line
  }

  public var id: GroceryIngredientLineID { lineID }
  public var recipe: Recipe? {
    guard case let .recipe(recipe, _) = source else { return nil }
    return recipe
  }
  public var section: IngredientSection? {
    guard case let .recipe(_, section) = source else { return nil }
    return section
  }
  public var noteParent: NoteIngredientParent? {
    guard case let .note(parent, _) = source else { return nil }
    return parent
  }
  public var title: String {
    switch source {
    case let .recipe(recipe, _): recipe.title
    case let .note(_, title): title
    }
  }
  public var lineID: GroceryIngredientLineID {
    switch source {
    case .recipe: .recipe(line.id)
    case .note(.mealPlan, _): .mealPlanNote(line.id)
    case .note(.menu, _): .menuNote(line.id)
    }
  }

  public func matches(_ row: MealPlanItemRowData) -> Bool {
    if let recipe { return row.item.recipeID == recipe.id }
    switch noteParent {
    case let .mealPlan(id): return row.menuItem == nil && row.item.id == id
    case let .menu(id): return row.menuItem?.id == id
    case nil: return false
    }
  }

  public func isAssumedPantryStaple(pantryStaples: [String], fixes: IngredientNameFixes) -> Bool {
    GroceryPantryAssumptions.isPantryStaple(line, pantryStaples: pantryStaples, fixes: fixes)
  }
}

public struct GroceryIngredientChoiceRequest: Sendable {
  public let recipeIDs: Set<Recipe.ID>
  public var mealPlanItems: [MealPlanItem]
  public var menuItems: [MenuItem]

  public init(recipeIDs: Set<Recipe.ID>, mealPlanItems: [MealPlanItem] = [], menuItems: [MenuItem] = []) {
    self.recipeIDs = recipeIDs
    self.mealPlanItems = mealPlanItems
    self.menuItems = menuItems
  }

  public init(rows: [MealPlanItemRowData]) {
    recipeIDs = Set(rows.compactMap(\.item.recipeID))
    mealPlanItems = rows.filter { $0.menuItem == nil }.map(\.item)
    menuItems = Array(Dictionary(rows.compactMap(\.menuItem).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }).values)
  }

  public func fetch(_ db: Database) throws -> [GroceryIngredientChoice] {
    var choices: [GroceryIngredientChoice] = []
    for recipeID in recipeIDs {
      guard let folded = try RecipeRepository.fetchDetailApplyingActiveVariation(recipeID: recipeID, in: db)
      else { continue }
      let sectionsByID = Dictionary(uniqueKeysWithValues: folded.detail.ingredientSections.map { ($0.id, $0) })
      choices += folded.detail.ingredientLines
        .filter(\.isShoppableForGroceries)
        .compactMap { line in
          guard let section = sectionsByID[line.sectionID] else { return nil }
          return GroceryIngredientChoice(recipe: folded.detail.recipe, section: section, line: line)
        }
    }
    for item in mealPlanItems where item.kind == .note {
      let parent = NoteIngredientParent.mealPlan(item.id)
      choices += try NoteIngredientRepository.lines(for: parent, in: db).map {
        GroceryIngredientChoice(parent: parent, title: item.title, line: $0)
      }
    }
    for item in menuItems where item.kind == .note {
      let parent = NoteIngredientParent.menu(item.id)
      choices += try NoteIngredientRepository.lines(for: parent, in: db).map {
        GroceryIngredientChoice(parent: parent, title: item.title, line: $0)
      }
    }
    return choices.sorted { lhs, rhs in
      let comparison = lhs.title.localizedStandardCompare(rhs.title)
      if comparison != .orderedSame { return comparison == .orderedAscending }
      if lhs.section?.sortOrder != rhs.section?.sortOrder {
        return (lhs.section?.sortOrder ?? 0) < (rhs.section?.sortOrder ?? 0)
      }
      if lhs.line.sortOrder != rhs.line.sortOrder { return lhs.line.sortOrder < rhs.line.sortOrder }
      return lhs.line.id.uuidString < rhs.line.id.uuidString
    }
  }
}
