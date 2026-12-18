import Foundation
import YesChefCore

struct GroceryIngredientSelectionPresentation: Identifiable, Sendable {
  let context: GroceryIngredientSelectionContext
  let choices: [GroceryIngredientChoice]
  var tripPlanning: GroceryMenuTripPlanning? = nil
  var calendarRows: [MealPlanItemRowData] = []
  var neededBy: [Recipe.ID: Int] = [:]
  var noteNeededBy: [NoteIngredientParent: Int] = [:]
  var coverage: [MealPlanItemRowID: [String]] = [:]

  var id: GroceryIngredientSelectionContext { context }
}

struct GroceryMenuTripPlanning: Sendable {
  var menu: CoreMenu
  var dishes: [MenuItem]
  var prepSteps: [PrepPlanStepRecord]
  var placement: MenuPlacement?
}

struct GroceryIngredientSelectionContext: Hashable, Sendable {
  enum Source: Hashable, Sendable {
    case recipe(Recipe.ID, ScaleContext)
    case calendarRange(from: Date, to: Date)
    case menu(CoreMenu.ID)
    case menuDay(CoreMenu.ID, dayOffset: Int)
  }

  var source: Source
  var title: String
  var subtitle: String?
  var displayScale: Double = 1
  var tripListTitle: String

  init(
    source: Source,
    title: String,
    subtitle: String?,
    displayScale: Double = 1,
    tripListTitle: String? = nil
  ) {
    self.source = source
    self.title = title
    self.subtitle = subtitle
    self.displayScale = displayScale
    self.tripListTitle = tripListTitle ?? title
  }
}

struct GroceryAddConfirmation: Identifiable, Hashable, Sendable {
  var sourceTitle: String
  var sourceSubtitle: String?
  var listTitle: String
  var ingredientCount: Int?

  var id: String {
    [sourceSubtitle, sourceTitle, listTitle, ingredientCount.map { String($0) }]
      .compactMap(\.self)
      .joined(separator: "|")
  }

  var message: String {
    if let ingredientCount {
      return "Added \(ingredientCount.formatted()) \(ingredientNoun(for: ingredientCount)) from \"\(sourceTitle)\" to \"\(listTitle)\"."
    } else {
      return "Added \"\(sourceTitle)\" to \"\(listTitle)\"."
    }
  }

  private func ingredientNoun(for count: Int) -> String {
    count == 1 ? "ingredient" : "ingredients"
  }
}
