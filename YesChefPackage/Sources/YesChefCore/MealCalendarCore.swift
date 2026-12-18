import Foundation
import SQLiteData

public struct MealPlanItemRowID: Hashable, Sendable, CustomStringConvertible {
  public var rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public static func manual(_ itemID: MealPlanItem.ID) -> Self {
    Self(rawValue: "meal:\(itemID.uuidString)")
  }

  public static func menu(placementID: MenuPlacement.ID, itemID: MenuItem.ID) -> Self {
    Self(rawValue: "menu:\(placementID.uuidString):\(itemID.uuidString)")
  }

  public var description: String { rawValue }
}

public struct MealPlanItemRowData: Identifiable, Equatable, Sendable {
  public var item: MealPlanItem
  public var recipe: Recipe?
  public var recipeIngredientLines: [String]
  public var noteIngredientLines: [String]
  public var source: RecipeSource?
  public var thumbnailData: Data?
  public var menu: Menu?
  public var menuPlacement: MenuPlacement?
  public var menuItem: MenuItem?

  public init(
    item: MealPlanItem,
    recipe: Recipe? = nil,
    recipeIngredientLines: [String] = [],
    noteIngredientLines: [String] = [],
    source: RecipeSource? = nil,
    thumbnailData: Data? = nil,
    menu: Menu? = nil,
    menuPlacement: MenuPlacement? = nil,
    menuItem: MenuItem? = nil
  ) {
    self.item = item
    self.recipe = recipe
    self.recipeIngredientLines = recipeIngredientLines
    self.noteIngredientLines = noteIngredientLines
    self.source = source
    self.thumbnailData = thumbnailData
    self.menu = menu
    self.menuPlacement = menuPlacement
    self.menuItem = menuItem
  }

  public var id: MealPlanItemRowID {
    if let menuPlacement, let menuItem {
      return .menu(placementID: menuPlacement.id, itemID: menuItem.id)
    }
    return .manual(item.id)
  }

  public var isFromMenu: Bool {
    menuPlacement != nil
  }

  public static func partitionForDayAgenda(_ rows: [Self]) -> (loose: [Self], menu: [Self]) {
    (rows.filter { !$0.isFromMenu }, rows.filter(\.isFromMenu))
  }

  public var displayTitle: String {
    recipe?.title ?? item.title
  }

  public var displayNotes: String? {
    item.notes
  }
}

/// Gregorian day arithmetic shared by calendar projection, menu groceries, history and bring-in.
public enum MenuPlacementDay {
  public static func date(
    for dayOffset: Int,
    from placement: MenuPlacement,
    calendar: Calendar = Calendar(identifier: .gregorian)
  ) -> Date? {
    calendar.date(
      byAdding: .day,
      value: dayOffset,
      to: placement.startDate
    )
  }

  public static func offset(
    of date: Date,
    from placement: MenuPlacement,
    calendar: Calendar = Calendar(identifier: .gregorian)
  ) -> Int? {
    let scheduledDay = calendar.startOfDay(for: date)
    let placementDay = calendar.startOfDay(for: placement.startDate)
    return calendar.dateComponents([.day], from: placementDay, to: scheduledDay).day
  }
}

public struct MealCalendarRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [MealPlanItemRowData] {
    try MealCalendarProjection.rows(in: db)
  }
}

enum MealCalendarProjection {
  static func rows(in db: Database) throws -> [MealPlanItemRowData] {
    let recipesByID = Dictionary(
      uniqueKeysWithValues: try Recipe.fetchAll(db)
        .filter { !$0.archived }
        .map { ($0.id, $0) }
    )
    let recipeIDs = Set(recipesByID.keys)
    let ingredientLinesByRecipeID = Dictionary(
      grouping: try IngredientLine.fetchAll(db)
        .filter { recipeIDs.contains($0.recipeID) },
      by: \.recipeID
    )
    let mealNoteLines = Dictionary(grouping: try MealPlanItemIngredient.fetchAll(db), by: \.mealPlanItemID)
    let menuNoteLines = Dictionary(grouping: try MenuItemIngredient.fetchAll(db), by: \.menuItemID)
    let sourcesByRecipeID = Dictionary(grouping: try RecipeSource.fetchAll(db), by: \.recipeID)
    let photoRows = try RecipePhoto
      .select {
        MealCalendarPhotoRow.Columns(
          recipeID: $0.recipeID,
          displayData: $0.displayData,
          thumbnailData: $0.thumbnailData,
          pixelWidth: $0.pixelWidth,
          pixelHeight: $0.pixelHeight,
          kind: $0.kind,
          sortOrder: $0.sortOrder
        )
      }
      .fetchAll(db)

    var thumbnailsByRecipeID: [Recipe.ID: MealCalendarPhotoRow] = [:]
    for row in photoRows where row.kind != .referenceDocument && row.listImageData != nil {
      guard let existingRow = thumbnailsByRecipeID[row.recipeID] else {
        thumbnailsByRecipeID[row.recipeID] = row
        continue
      }
      if row.listSortKey < existingRow.listSortKey {
        thumbnailsByRecipeID[row.recipeID] = row
      }
    }

    let manualRows: [MealPlanItemRowData] = try MealPlanItem.fetchAll(db)
      .compactMap { item -> MealPlanItemRowData? in
        let recipe = item.recipeID.flatMap { recipesByID[$0] }
        if item.kind == .recipe && item.recipeID != nil && recipe == nil {
          return nil
        }
        return MealPlanItemRowData(
          item: item,
          recipe: recipe,
          recipeIngredientLines: recipe.map { recipe in
            (ingredientLinesByRecipeID[recipe.id] ?? [])
              .sorted { $0.sortOrder < $1.sortOrder }
              .map(\.originalText)
          } ?? [],
          noteIngredientLines: (mealNoteLines[item.id] ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.originalText),
          source: recipe.map { sourcesByRecipeID[$0.id]?.first } ?? nil,
          thumbnailData: recipe.flatMap { thumbnailsByRecipeID[$0.id]?.listImageData }
        )
      }

    let menuRows = try projectedMenuRows(
      db,
      recipesByID: recipesByID,
      ingredientLinesByRecipeID: ingredientLinesByRecipeID,
      menuNoteLines: menuNoteLines,
      sourcesByRecipeID: sourcesByRecipeID,
      thumbnailsByRecipeID: thumbnailsByRecipeID
    )

    return (manualRows + menuRows)
      .sorted(by: areMealPlanRowsInIncreasingOrder)
  }

  private static func projectedMenuRows(
    _ db: Database,
    recipesByID: [Recipe.ID: Recipe],
    ingredientLinesByRecipeID: [Recipe.ID: [IngredientLine]],
    menuNoteLines: [MenuItem.ID: [MenuItemIngredient]],
    sourcesByRecipeID: [Recipe.ID: [RecipeSource]],
    thumbnailsByRecipeID: [Recipe.ID: MealCalendarPhotoRow]
  ) throws -> [MealPlanItemRowData] {
    let menusByID = Dictionary(uniqueKeysWithValues: try Menu.fetchAll(db).map { ($0.id, $0) })
    let itemsByMenuID = Dictionary(grouping: try MenuItem.fetchAll(db), by: \.menuID)

    return try MenuPlacement.fetchAll(db).flatMap { placement -> [MealPlanItemRowData] in
      guard let menu = menusByID[placement.menuID] else { return [] }
      return (itemsByMenuID[placement.menuID] ?? []).compactMap { menuItem in
        guard
          let scheduledDate = MenuPlacementDay.date(for: menuItem.dayOffset, from: placement)
        else { return nil }

        let item = MealPlanItem(
          id: menuItem.id,
          kind: menuItem.kind,
          recipeID: menuItem.recipeID,
          title: menuItem.title,
          scheduledDate: scheduledDate,
          mealSlot: menuItem.mealSlot,
          notes: menuItem.notes,
          sortOrder: menuItem.sortOrder,
          dateCreated: menuItem.dateCreated,
          dateModified: menuItem.dateModified,
          scale: menuItem.scale
        )
        let recipe = menuItem.recipeID.flatMap { recipesByID[$0] }
        if menuItem.kind == .recipe && menuItem.recipeID != nil && recipe == nil {
          return nil
        }
        return MealPlanItemRowData(
          item: item,
          recipe: recipe,
          recipeIngredientLines: recipe.map { recipe in
            (ingredientLinesByRecipeID[recipe.id] ?? [])
              .sorted { $0.sortOrder < $1.sortOrder }
              .map(\.originalText)
          } ?? [],
          noteIngredientLines: (menuNoteLines[menuItem.id] ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.originalText),
          source: recipe.map { sourcesByRecipeID[$0.id]?.first } ?? nil,
          thumbnailData: recipe.flatMap { thumbnailsByRecipeID[$0.id]?.listImageData },
          menu: menu,
          menuPlacement: placement,
          menuItem: menuItem
        )
      }
    }
  }
}

/// Calendar-derived cooking history. A past planned recipe is intentionally treated as cooked for
/// this projection; this is a planned-as-proxy signal, not an explicit cook log.
public enum RecipeCookingHistory {
  public typealias LastCookedValue = (lastCookedAt: Date, timesCooked: Int)

  public static func lastCookedValues(
    onOrBefore today: Date,
    in db: Database
  ) throws -> [Recipe.ID: LastCookedValue] {
    var values: [Recipe.ID: LastCookedValue] = try MealPlanItem
      .where {
        $0.kind.eq(MealPlanItemKind.recipe)
          && $0.recipeID.isNot(nil)
          && $0.scheduledDate.lte(today)
      }
      .group(by: \.recipeID)
      .select {
        RecipeLastCookedRow.Columns(
          recipeID: $0.recipeID,
          lastCookedAt: $0.scheduledDate.max(),
          timesCooked: $0.id.count()
        )
      }
      .fetchAll(db)
      .reduce(into: [:]) { result, row in
        guard let recipeID = row.recipeID, let lastCookedAt = row.lastCookedAt else { return }
        result[recipeID] = (lastCookedAt: lastCookedAt, timesCooked: row.timesCooked)
      }

    let placements = try MenuPlacement.fetchAll(db)
    let placementsByMenuID = Dictionary(grouping: placements, by: \.menuID)
    let recipeMenuItems = try MenuItem.fetchAll(db).filter { $0.kind == .recipe && $0.recipeID != nil }
    for menu in try Menu.fetchAll(db) {
      guard let menuPlacements = placementsByMenuID[menu.id] else { continue }
      for item in recipeMenuItems where item.menuID == menu.id {
        for placement in menuPlacements {
          guard let recipeID = item.recipeID,
            let date = MenuPlacementDay.date(for: item.dayOffset, from: placement), date <= today
          else { continue }
          addCookingHistory(date, for: recipeID, to: &values)
        }
      }
    }
    return values
  }

  public static func lastCookedValue(
    for recipeID: Recipe.ID,
    onOrBefore today: Date,
    in db: Database
  ) throws -> LastCookedValue? {
    var values: [Recipe.ID: LastCookedValue] = [:]
    if let value = try (MealPlanItem
      .where {
        $0.kind.eq(MealPlanItemKind.recipe)
          && $0.recipeID.eq(recipeID)
          && $0.scheduledDate.lte(today)
      }
      .group(by: \.recipeID)
      .select {
        RecipeLastCookedRow.Columns(
          recipeID: $0.recipeID,
          lastCookedAt: $0.scheduledDate.max(),
          timesCooked: $0.id.count()
        )
      }
      .fetchOne(db)), let lastCookedAt = value.lastCookedAt {
      values[recipeID] = (lastCookedAt: lastCookedAt, timesCooked: value.timesCooked)
    }

    let matchingItems = try MenuItem
      .where { $0.kind.eq(MealPlanItemKind.recipe) && $0.recipeID.eq(recipeID) }
      .fetchAll(db)
    let itemsByMenuID = Dictionary(grouping: matchingItems, by: \.menuID)
    let menuIDs = Set(itemsByMenuID.keys)
    for placement in try MenuPlacement.fetchAll(db) where menuIDs.contains(placement.menuID) {
      for item in itemsByMenuID[placement.menuID] ?? [] {
        guard let date = MenuPlacementDay.date(for: item.dayOffset, from: placement), date <= today else { continue }
        addCookingHistory(date, for: recipeID, to: &values)
      }
    }
    return values[recipeID]
  }
}

private func addCookingHistory(
  _ date: Date,
  for recipeID: Recipe.ID,
  to values: inout [Recipe.ID: RecipeCookingHistory.LastCookedValue]
) {
  if let existing = values[recipeID] {
    values[recipeID] = (
      lastCookedAt: max(existing.lastCookedAt, date),
      timesCooked: existing.timesCooked + 1
    )
  } else {
    values[recipeID] = (lastCookedAt: date, timesCooked: 1)
  }
}

public struct RecipeLastCookedAtRequest: FetchKeyRequest {
  public let recipeID: Recipe.ID
  public let today: Date

  public init(recipeID: Recipe.ID, today: Date = Date()) {
    self.recipeID = recipeID
    self.today = today
  }

  public func fetch(_ db: Database) throws -> Date? {
    try RecipeCookingHistory.lastCookedValue(for: recipeID, onOrBefore: today, in: db)?.lastCookedAt
  }
}

@Selection
private struct RecipeLastCookedRow: Equatable, Sendable {
  let recipeID: Recipe.ID?
  let lastCookedAt: Date?
  let timesCooked: Int
}

public enum MealCalendarRepository {
  @discardableResult
  public static func addRecipeItem(
    recipeID: Recipe.ID,
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    notes: String?,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> MealPlanItem.ID {
    guard let recipe = try Recipe.find(recipeID).fetchOne(db), !recipe.archived else {
      throw MealCalendarRepositoryError.recipeNotFound(recipeID)
    }

    let item = MealPlanItem(
      id: uuid(),
      kind: .recipe,
      recipeID: recipeID,
      title: recipe.title,
      scheduledDate: scheduledDate,
      mealSlot: mealSlot,
      notes: notes?.nonEmptyMealCalendarText,
      sortOrder: try nextSortOrder(on: scheduledDate, mealSlot: mealSlot, in: db),
      dateCreated: now,
      dateModified: now
    )
    try MealPlanItem.insert { item }.execute(db)
    return item.id
  }

  @discardableResult
  public static func addRecipeItems(
    recipeIDs: [Recipe.ID],
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    notes: String?,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> [MealPlanItem.ID] {
    var itemIDs: [MealPlanItem.ID] = []
    for recipeID in recipeIDs {
      let itemID = try addRecipeItem(
        recipeID: recipeID,
        on: scheduledDate,
        mealSlot: mealSlot,
        notes: notes,
        in: db,
        now: now,
        uuid: uuid
      )
      itemIDs.append(itemID)
    }
    return itemIDs
  }

  @discardableResult
  public static func addNoteItem(
    title: String,
    notes: String?,
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> MealPlanItem.ID {
    guard let title = title.nonEmptyMealCalendarText else {
      throw MealCalendarRepositoryError.emptyTitle
    }

    let item = MealPlanItem(
      id: uuid(),
      kind: .note,
      title: title,
      scheduledDate: scheduledDate,
      mealSlot: mealSlot,
      notes: notes?.nonEmptyMealCalendarText,
      sortOrder: try nextSortOrder(on: scheduledDate, mealSlot: mealSlot, in: db),
      dateCreated: now,
      dateModified: now
    )
    try MealPlanItem.insert { item }.execute(db)
    return item.id
  }

  @discardableResult
  public static func addComplementItem(
    _ suggestion: MealPlanComplementSuggestion,
    on scheduledDate: Date,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> MealPlanItem.ID {
    guard let title = suggestion.title.nonEmptyMealCalendarText else {
      throw MealCalendarRepositoryError.emptyTitle
    }

    let item = MealPlanItem(
      id: uuid(),
      kind: .note,
      title: title,
      scheduledDate: scheduledDate,
      mealSlot: suggestion.mealSlot,
      notes: suggestion.body?.nonEmptyMealCalendarText,
      sortOrder: try nextSortOrder(on: scheduledDate, mealSlot: suggestion.mealSlot, in: db),
      dateCreated: now,
      dateModified: now
    )
    try MealPlanItem.insert { item }.execute(db)
    return item.id
  }

  public static func updateRecipeItem(
    itemID: MealPlanItem.ID,
    recipeID: Recipe.ID,
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    notes: String?,
    in db: Database,
    now: Date
  ) throws {
    guard var item = try MealPlanItem.find(itemID).fetchOne(db) else {
      throw MealCalendarRepositoryError.itemNotFound(itemID)
    }
    guard let recipe = try Recipe.find(recipeID).fetchOne(db), !recipe.archived else {
      throw MealCalendarRepositoryError.recipeNotFound(recipeID)
    }

    let isMoving = item.scheduledDate != scheduledDate || item.mealSlot != mealSlot
    try NoteIngredientRepository.delete(for: .mealPlan(itemID), in: db)
    item.kind = .recipe
    item.recipeID = recipeID
    item.title = recipe.title
    item.scheduledDate = scheduledDate
    item.mealSlot = mealSlot
    item.notes = notes?.nonEmptyMealCalendarText
    item.sortOrder = isMoving ? try nextSortOrder(on: scheduledDate, mealSlot: mealSlot, in: db) : item.sortOrder
    item.dateModified = now
    try MealPlanItem.upsert { item }.execute(db)
  }

  public static func updateNoteItem(
    itemID: MealPlanItem.ID,
    title: String,
    notes: String?,
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    in db: Database,
    now: Date
  ) throws {
    guard var item = try MealPlanItem.find(itemID).fetchOne(db) else {
      throw MealCalendarRepositoryError.itemNotFound(itemID)
    }
    guard let title = title.nonEmptyMealCalendarText else {
      throw MealCalendarRepositoryError.emptyTitle
    }

    let isMoving = item.scheduledDate != scheduledDate || item.mealSlot != mealSlot
    item.kind = .note
    item.recipeID = nil
    item.title = title
    item.scheduledDate = scheduledDate
    item.mealSlot = mealSlot
    item.notes = notes?.nonEmptyMealCalendarText
    item.sortOrder = isMoving ? try nextSortOrder(on: scheduledDate, mealSlot: mealSlot, in: db) : item.sortOrder
    item.dateModified = now
    try MealPlanItem.upsert { item }.execute(db)
  }

  public static func reorderItems(
    itemIDs: [MealPlanItem.ID],
    destinationDay: Date,
    destinationSlot: MealPlanItemSlot,
    before: MealPlanItem.ID?,
    in db: Database,
    now: Date
  ) throws {
    guard !itemIDs.isEmpty else { return }
    let calendar = Calendar.current
    let start = calendar.startOfDay(for: destinationDay)
    let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
    let allItems = try MealPlanItem
      .where { $0.scheduledDate.gte(start) && $0.scheduledDate.lt(end) }
      .fetchAll(db)
    let recipeIDs = Set(allItems.compactMap(\.recipeID))
    let recipes = Dictionary(uniqueKeysWithValues: try Recipe.where { $0.id.in(recipeIDs) }
      .fetchAll(db).map { ($0.id, $0) })
    let byID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })
    let moved = try itemIDs.map { id in
      guard let item = byID[id] else { throw MealCalendarRepositoryError.itemNotFound(id) }
      return item
    }
    let movedIDs = Set(itemIDs)
    guard movedIDs.count == itemIDs.count else { throw MealCalendarRepositoryError.invalidReorderDestination }
    if let before {
      guard let target = byID[before], target.mealSlot == destinationSlot, !movedIDs.contains(before)
      else { throw MealCalendarRepositoryError.invalidReorderDestination }
    }
    let slots = Set(moved.map(\.mealSlot)).union([destinationSlot])
    for slot in slots {
      var items = allItems.filter { $0.mealSlot == slot && !movedIDs.contains($0.id) }
        .sorted { lhs, rhs in
          let left = MealPlanItemRowData(item: lhs, recipe: lhs.recipeID.flatMap { recipes[$0] })
          let right = MealPlanItemRowData(item: rhs, recipe: rhs.recipeID.flatMap { recipes[$0] })
          return areMealPlanRowsInIncreasingOrder(left, right)
        }
      if slot == destinationSlot {
        let index = before.flatMap { id in items.firstIndex { $0.id == id } } ?? items.count
        items.insert(contentsOf: moved, at: index)
      }
      for (order, item) in items.enumerated() where item.mealSlot != slot || item.sortOrder != order {
        var updated = item
        updated.mealSlot = slot
        updated.sortOrder = order
        updated.dateModified = now
        try MealPlanItem.upsert { updated }.execute(db)
      }
    }
  }

  public static func deleteItem(
    itemID: MealPlanItem.ID,
    in db: Database
  ) throws {
    try CalendarPrepRepository.delete(for: itemID, in: db)
    try LearningRepository.deleteAll(sourceType: .mealPlan, sourceID: itemID, in: db)
    try MealPlanItem.find(itemID).delete().execute(db)
  }

  private static func nextSortOrder(
    on scheduledDate: Date,
    mealSlot: MealPlanItemSlot,
    in db: Database
  ) throws -> Int {
    let items = try MealPlanItem
      .where {
        $0.scheduledDate.eq(scheduledDate)
          && $0.mealSlot.eq(mealSlot)
      }
      .fetchAll(db)
    return (items.map(\.sortOrder).max() ?? -1) + 1
  }
}

public enum MealCalendarRepositoryError: Error, Equatable, Sendable {
  case invalidReorderDestination
  case emptyMakeAheadStrategy
  case emptyTitle
  case itemNotFound(MealPlanItem.ID)
  case recipeNotFound(Recipe.ID)
}

@Selection
private struct MealCalendarPhotoRow: Equatable, Sendable {
  let recipeID: Recipe.ID
  let displayData: Data?
  let thumbnailData: Data?
  let pixelWidth: Int?
  let pixelHeight: Int?
  let kind: RecipePhotoKind
  let sortOrder: Int

  var listImageData: Data? {
    thumbnailData ?? displayData
  }

  var listSortKey: MealCalendarPhotoSortKey {
    MealCalendarPhotoSortKey(
      isLowResolution: Swift.max(pixelWidth ?? 0, pixelHeight ?? 0) < 700,
      kindRank: kind == .hero ? 0 : 1,
      sortOrder: sortOrder
    )
  }
}

private struct MealCalendarPhotoSortKey: Comparable {
  var isLowResolution: Bool
  var kindRank: Int
  var sortOrder: Int

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.isLowResolution != rhs.isLowResolution {
      return !lhs.isLowResolution
    }
    if lhs.kindRank != rhs.kindRank {
      return lhs.kindRank < rhs.kindRank
    }
    return lhs.sortOrder < rhs.sortOrder
  }
}

func areMealPlanRowsInIncreasingOrder(
  _ lhs: MealPlanItemRowData,
  _ rhs: MealPlanItemRowData
) -> Bool {
  if lhs.item.scheduledDate != rhs.item.scheduledDate {
    return lhs.item.scheduledDate < rhs.item.scheduledDate
  }
  if lhs.item.mealSlot.sortOrder != rhs.item.mealSlot.sortOrder {
    return lhs.item.mealSlot.sortOrder < rhs.item.mealSlot.sortOrder
  }
  if lhs.item.sortOrder != rhs.item.sortOrder {
    return lhs.item.sortOrder < rhs.item.sortOrder
  }
  if lhs.isFromMenu != rhs.isFromMenu {
    return !lhs.isFromMenu
  }
  let titleComparison = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle)
  if titleComparison != .orderedSame {
    return titleComparison == .orderedAscending
  }
  return lhs.id.rawValue < rhs.id.rawValue
}

private extension String {
  var nonEmptyMealCalendarText: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
