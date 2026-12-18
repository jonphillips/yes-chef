import Foundation
import SQLiteData

extension GroceryRepository {
  @discardableResult
  public static func addRecipe(
    recipeID: Recipe.ID,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    let recipe = try requireRecipe(recipeID, in: db)
    return try addRecipeIngredients(
      recipe: recipe, groceryListID: groceryListID,
      source: GroceryItemSourceDraft(origin: .recipe, sourceTitle: recipe.title),
      in: db, now: now, uuid: uuid, includedIngredientLineIDs: includedIngredientLineIDs
    )
  }

  @discardableResult
  public static func addMealPlanItem(
    itemID: MealPlanItem.ID,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    let item = try requireMealPlanItem(itemID, in: db)
    guard item.kind == .note || (item.kind == .recipe && item.recipeID != nil) else {
      throw GroceryRepositoryError.mealPlanItemHasNoRecipe(itemID)
    }
    return try addCalendarIngredients(item, menu: nil, placement: nil, menuItem: nil,
      groceryListID: groceryListID, in: db, now: now, uuid: uuid,
      includedIngredientLineIDs: includedIngredientLineIDs)
  }

  @discardableResult
  public static func addMenuItem(
    itemID: MenuItem.ID,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    guard let item = try MenuItem.find(itemID).fetchOne(db) else {
      throw GroceryRepositoryError.menuItemNotFound(itemID)
    }
    guard item.kind == .note || (item.kind == .recipe && item.recipeID != nil) else {
      throw GroceryRepositoryError.menuItemHasNoRecipe(itemID)
    }
    let menu = try requireMenu(item.menuID, in: db)
    return try addMenuIngredients(item, menu: menu, placement: nil,
      groceryListID: groceryListID, in: db, now: now, uuid: uuid,
      includedIngredientLineIDs: includedIngredientLineIDs)
  }

  @discardableResult
  public static func addMealPlanRows(
    _ rows: [MealPlanItemRowData],
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    var ids: [GroceryItem.ID] = []
    for row in rows where row.item.kind == .note || (row.item.kind == .recipe && row.item.recipeID != nil) {
      do {
        ids += try addCalendarIngredients(row.item, menu: row.menu, placement: row.menuPlacement, menuItem: row.menuItem,
          groceryListID: groceryListID, in: db, now: now, uuid: uuid,
          includedIngredientLineIDs: includedIngredientLineIDs)
      } catch GroceryRepositoryError.noShoppableIngredients {
        continue
      }
    }
    guard !ids.isEmpty else { throw GroceryRepositoryError.noShoppableIngredients }
    return ids
  }

  @discardableResult
  public static func addMenu(
    menuID: Menu.ID,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil,
    dayOffset: Int? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    let menu = try requireMenu(menuID, in: db)
    return try addMenuItems(menu: menu, placement: nil, dayOffset: dayOffset,
      groceryListID: groceryListID, in: db, now: now, uuid: uuid,
      includedIngredientLineIDs: includedIngredientLineIDs)
  }

  @discardableResult
  public static func addMenuPlacement(
    placementID: MenuPlacement.ID,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    _ = try requireList(groceryListID, in: db)
    let placement = try requireMenuPlacement(placementID, in: db)
    let menu = try requireMenu(placement.menuID, in: db)
    return try addMenuItems(menu: menu, placement: placement, dayOffset: nil,
      groceryListID: groceryListID, in: db, now: now, uuid: uuid,
      includedIngredientLineIDs: includedIngredientLineIDs)
  }

  private static func addMenuItems(
    menu: Menu, placement: MenuPlacement?, dayOffset: Int?, groceryListID: GroceryList.ID,
    in db: Database, now: Date, uuid: () -> UUID, includedIngredientLineIDs: Set<GroceryIngredientLineID>?
  ) throws -> [GroceryItem.ID] {
    let items = try MenuItem.where { $0.menuID.eq(menu.id) }.fetchAll(db)
      .filter { dayOffset == nil || $0.dayOffset == dayOffset }
      .sorted(by: areMenuItemsInIncreasingOrder)
    var ids: [GroceryItem.ID] = []
    for item in items where item.kind == .note || (item.kind == .recipe && item.recipeID != nil) {
      do {
        ids += try addMenuIngredients(item, menu: menu, placement: placement,
          groceryListID: groceryListID, in: db, now: now, uuid: uuid,
          includedIngredientLineIDs: includedIngredientLineIDs)
      } catch GroceryRepositoryError.noShoppableIngredients {
        continue
      }
    }
    guard !ids.isEmpty else { throw GroceryRepositoryError.noShoppableIngredients }
    return ids
  }

  private static func addMenuIngredients(
    _ item: MenuItem, menu: Menu, placement: MenuPlacement?, groceryListID: GroceryList.ID,
    in db: Database, now: Date, uuid: () -> UUID, includedIngredientLineIDs: Set<GroceryIngredientLineID>?
  ) throws -> [GroceryItem.ID] {
    let recipe = try item.recipeID.map { try requireRecipe($0, in: db) }
    let source = GroceryItemSourceDraft(
      origin: placement == nil ? .menu : .menuPlacement,
      menuID: menu.id, menuItemID: item.id, menuPlacementID: placement?.id,
      scheduledDate: placement.flatMap { MenuPlacementDay.date(for: item.dayOffset, from: $0) },
      mealSlot: item.mealSlot, sourceTitle: menu.title, sourceSubtitle: recipe?.title ?? item.title
    )
    if item.kind == .note {
      return try addNoteIngredients(parent: .menu(item.id), groceryListID: groceryListID,
        source: source, in: db, now: now, uuid: uuid, includedIngredientLineIDs: includedIngredientLineIDs)
    }
    guard let recipe else { throw GroceryRepositoryError.noShoppableIngredients }
    return try addRecipeIngredients(recipe: recipe, groceryListID: groceryListID, source: source,
      in: db, now: now, uuid: uuid, includedIngredientLineIDs: includedIngredientLineIDs)
  }

  private static func addCalendarIngredients(
    _ item: MealPlanItem, menu: Menu?, placement: MenuPlacement?, menuItem: MenuItem?,
    groceryListID: GroceryList.ID, in db: Database, now: Date, uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>?
  ) throws -> [GroceryItem.ID] {
    let recipe = try item.recipeID.map { try requireRecipe($0, in: db) }
    let source: GroceryItemSourceDraft
    if let menu, let placement, let menuItem {
      source = GroceryItemSourceDraft(origin: .menuPlacement, menuID: menu.id, menuItemID: menuItem.id,
        menuPlacementID: placement.id, scheduledDate: item.scheduledDate, mealSlot: item.mealSlot,
        sourceTitle: menu.title, sourceSubtitle: recipe?.title ?? item.title)
    } else {
      source = GroceryItemSourceDraft(origin: .calendarItem, mealPlanItemID: item.id,
        scheduledDate: item.scheduledDate, mealSlot: item.mealSlot,
        sourceTitle: recipe?.title ?? "Meal Calendar", sourceSubtitle: item.kind == .note ? item.title : item.mealSlot.title)
    }
    if item.kind == .note {
      let parent: NoteIngredientParent = menuItem.map { .menu($0.id) } ?? .mealPlan(item.id)
      return try addNoteIngredients(parent: parent, groceryListID: groceryListID, source: source,
        in: db, now: now, uuid: uuid, includedIngredientLineIDs: includedIngredientLineIDs)
    }
    guard let recipe else { throw GroceryRepositoryError.noShoppableIngredients }
    return try addRecipeIngredients(recipe: recipe, groceryListID: groceryListID, source: source,
      in: db, now: now, uuid: uuid, includedIngredientLineIDs: includedIngredientLineIDs)
  }
}
