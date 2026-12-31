import Foundation
import YesChefCore

struct MenuEditPlacementDraft: Identifiable, Hashable, Sendable {
  var id = UUID()
  var placementID: MenuPlacement.ID?
  var originalStartDate: Date?
  var startDate: Date

  init(placementID: MenuPlacement.ID? = nil, startDate: Date) {
    self.placementID = placementID
    self.originalStartDate = placementID == nil ? nil : startDate
    self.startDate = startDate
  }
}

struct MenuEditDraftContext: Identifiable {
  var menuID: CoreMenu.ID
  var opened: CoreMenu
  var title: String
  var notes: String
  var dayCount: Int
  var minimumDayCount: Int
  var placements: [MenuEditPlacementDraft]
  var bringInOffer: MenuBringInOffer?

  var id: CoreMenu.ID { menuID }
}

struct MenuPlacementDeletionContext: Identifiable, Hashable, Sendable {
  var placementID: MenuPlacement.ID
  var menuTitle: String
  var startDate: Date

  var id: MenuPlacement.ID { placementID }
}

struct MenuItemDraftContext: Hashable, Sendable {
  var itemID: MenuItem.ID?
  var opened: MenuItem? = nil
  var openedIngredients = ""
  var menuID: CoreMenu.ID
  var menuTitle: String
  var dayCount: Int
  var kind: MealPlanItemKind = .recipe
  var dayOffset: Int = 0
  var mealSlot: MealPlanItemSlot = .dinner
  var recipeID: Recipe.ID?
  var noteTitle: String = ""
  var notes: String = ""
  var ingredients: String = ""

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.itemID == rhs.itemID && lhs.menuID == rhs.menuID && lhs.kind == rhs.kind
      && lhs.dayOffset == rhs.dayOffset && lhs.mealSlot == rhs.mealSlot && lhs.recipeID == rhs.recipeID
      && lhs.noteTitle == rhs.noteTitle && lhs.notes == rhs.notes && lhs.ingredients == rhs.ingredients
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(itemID)
    hasher.combine(menuID)
    hasher.combine(kind)
    hasher.combine(dayOffset)
    hasher.combine(mealSlot)
    hasher.combine(recipeID)
    hasher.combine(noteTitle)
    hasher.combine(notes)
    hasher.combine(ingredients)
  }

  var isEditing: Bool { itemID != nil }
}

struct MenuItemDeletionContext: Identifiable, Hashable, Sendable {
  var itemID: MenuItem.ID
  var title: String

  var id: MenuItem.ID { itemID }
}

struct MenuBringInPresentation: Hashable, Identifiable {
  var menuID: CoreMenu.ID
  var menuTitle: String
  var offer: MenuBringInOffer

  var id: CoreMenu.ID { menuID }

  var message: String {
    var lines: [String] = []
    if offer.looseCalendarItemCount > 0 {
      let count = offer.looseCalendarItemCount
      lines.append("\(count) calendar item\(count == 1 ? "" : "s")")
    }
    lines += offer.containedPlacements.map { placement in
      let dishes = "\(placement.dishCount) dish\(placement.dishCount == 1 ? "" : "es")"
      let steps = "\(placement.prepStepCount) prep step\(placement.prepStepCount == 1 ? "" : "s")"
      return "\(placement.title) — \(dishes), \(steps)"
    }
    lines += offer.partiallyOverlappingMenuTitles.map {
      "\($0) overlaps these days but runs past them, so it stays as is."
    }
    return lines.joined(separator: "\n")
  }
}
