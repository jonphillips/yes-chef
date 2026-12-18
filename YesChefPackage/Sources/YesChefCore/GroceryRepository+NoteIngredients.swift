import Foundation
import SQLiteData

extension GroceryRepository {
  static func addNoteIngredients(
    parent: NoteIngredientParent,
    groceryListID: GroceryList.ID,
    source: GroceryItemSourceDraft,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>?
  ) throws -> [GroceryItem.ID] {
    let lines = try NoteIngredientRepository.lines(for: parent, in: db).filter { line in
      let id: GroceryIngredientLineID
      switch parent {
      case .mealPlan: id = .mealPlanNote(line.id)
      case .menu: id = .menuNote(line.id)
      }
      return includedIngredientLineIDs?.contains(id) ?? true
    }
    guard !lines.isEmpty else { throw GroceryRepositoryError.noShoppableIngredients }
    let fixes = try IngredientNameFixes.load(in: db)
    let scale = try groceryScale(recipeID: nil, menuItemID: source.menuItemID,
      mealPlanItemID: source.mealPlanItemID, in: db)
    var sortOrder = try nextItemSortOrder(groceryListID: groceryListID, in: db)
    var ids: [GroceryItem.ID] = []
    for line in lines {
      ids.append(try addOrConsolidateGeneratedItem(
        GroceryGeneratedItemDraft(line: line, scale: scale, fixes: fixes),
        groceryListID: groceryListID,
        source: PendingGroceryItemSource(
          id: uuid(), origin: source.origin, noteIngredientID: line.id,
          mealPlanItemID: source.mealPlanItemID, menuID: source.menuID, menuItemID: source.menuItemID,
          menuPlacementID: source.menuPlacementID, scheduledDate: source.scheduledDate,
          mealSlot: source.mealSlot, sourceTitle: source.sourceTitle, sourceSubtitle: source.sourceSubtitle,
          ingredientText: line.originalText, dateCreated: now
        ),
        sortOrder: &sortOrder, in: db, now: now, uuid: uuid, fixes: fixes
      ))
    }
    return ids
  }

}
