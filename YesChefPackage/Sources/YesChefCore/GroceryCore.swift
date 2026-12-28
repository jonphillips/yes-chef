import Foundation
import SQLiteData

public struct GroceryItemRowData: Identifiable, Equatable, Sendable {
  public var item: GroceryItem
  public var sources: [GroceryItemSource]

  public init(item: GroceryItem, sources: [GroceryItemSource] = []) {
    self.item = item
    self.sources = sources
  }

  public var id: GroceryItem.ID { item.id }
}

public enum GrocerySameAsCandidates {
  public static func alreadyMatched(
    for itemID: GroceryItem.ID,
    from rows: [GroceryItemRowData],
    fixes: IngredientNameFixes
  ) -> [GroceryItemRowData] {
    guard let item = rows.first(where: { $0.id == itemID }),
          let name = fixes.canonicalName(item.item.canonicalName ?? item.item.title)
    else { return [] }
    return rows.filter {
      $0.id != itemID && fixes.canonicalName($0.item.canonicalName ?? $0.item.title) == name
    }
  }

  public static func rows(
    for itemID: GroceryItem.ID,
    from rows: [GroceryItemRowData],
    fixes: IngredientNameFixes
  ) -> [GroceryItemRowData] {
    guard let item = rows.first(where: { $0.id == itemID }) else { return [] }
    let itemName = fixes.canonicalName(item.item.canonicalName ?? item.item.title)
    return rows.filter { row in
      guard row.id != itemID else { return false }
      guard let itemName else { return true }
      return fixes.canonicalName(row.item.canonicalName ?? row.item.title) != itemName
    }
  }
}

public struct GroceryListRowData: Identifiable, Equatable, Sendable {
  public var list: GroceryList
  public var itemCount: Int
  public var remainingItemCount: Int

  public init(list: GroceryList, itemCount: Int = 0, remainingItemCount: Int = 0) {
    self.list = list
    self.itemCount = itemCount
    self.remainingItemCount = remainingItemCount
  }

  public var id: GroceryList.ID { list.id }
}

public struct GroceryListRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [GroceryListRowData] {
    let itemsByListID = Dictionary(grouping: try GroceryItem.fetchAll(db), by: \.groceryListID)

    return try GroceryList.fetchAll(db)
      .map { list in
        let items = itemsByListID[list.id] ?? []
        return GroceryListRowData(
          list: list,
          itemCount: items.count,
          remainingItemCount: items.filter { !$0.isPurchased }.count
        )
      }
      .sorted(by: areGroceryListRowsInIncreasingOrder)
  }
}

public struct GroceryItemListRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [GroceryItemRowData] {
    let sourcesByItemID = Dictionary(grouping: try GroceryItemSource.fetchAll(db), by: \.groceryItemID)

    let fixes = try IngredientNameFixes.load(in: db)
    let items = try GroceryItem.fetchAll(db)
    let keys = Dictionary(uniqueKeysWithValues: items.map {
      ($0.id, fixes.canonicalName($0.canonicalName ?? $0.title) ?? $0.title)
    })
    return items
      .map { item in
        GroceryItemRowData(
          item: item,
          sources: (sourcesByItemID[item.id] ?? [])
            .sorted(by: areGroceryItemSourcesInIncreasingOrder)
        )
      }
      .sorted {
        areGroceryItemRowsInIncreasingOrder($0, $1, keys: keys)
      }
  }
}

public struct PantryItemListRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [PantryItem] {
    try PantryItem.fetchAll(db)
      .sorted(by: arePantryItemsInIncreasingOrder)
  }
}

public struct GroceryMenuRecipeIDsRequest: Sendable {
  public let menuID: Menu.ID
  public let dayOffset: Int?

  public init(menuID: Menu.ID, dayOffset: Int? = nil) {
    self.menuID = menuID
    self.dayOffset = dayOffset
  }

  public func fetch(_ db: Database) throws -> Set<Recipe.ID> {
    Set(
      try MenuItem.where { $0.menuID.eq(menuID) }
        .fetchAll(db)
        .filter { $0.kind == .recipe && (dayOffset == nil || $0.dayOffset == dayOffset) }
        .compactMap(\.recipeID)
    )
  }
}

public enum GroceryRepository {
  public static let defaultListTitle = "My Grocery List"

  @discardableResult
  public static func ensureDefaultList(
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> GroceryList.ID {
    let lists = try GroceryList.fetchAll(db).sorted(by: areGroceryListsInIncreasingOrder)
    if let defaultList = try reconciledDefaultList(in: db, lists: lists, now: now) {
      return defaultList.id
    }
    if let firstList = lists.first {
      var list = firstList
      list.isDefault = true
      list.dateModified = now
      try GroceryList.upsert { list }.execute(db)
      return firstList.id
    }

    let list = GroceryList(
      id: uuid(),
      title: defaultListTitle,
      sortOrder: 0,
      isDefault: true,
      dateCreated: now,
      dateModified: now
    )
    try GroceryList.insert { list }.execute(db)
    return list.id
  }

  @discardableResult
  public static func addList(
    title: String,
    remindersListName: String? = nil,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> GroceryList.ID {
    guard let title = title.nonEmptyGroceryText else {
      throw GroceryRepositoryError.emptyListTitle
    }
    let isFirstList = try GroceryList.fetchCount(db) == 0

    let list = GroceryList(
      id: uuid(),
      title: title,
      sortOrder: try nextListSortOrder(in: db),
      isDefault: isFirstList,
      remindersListName: remindersListName?.nonEmptyGroceryText,
      dateCreated: now,
      dateModified: now
    )
    try GroceryList.insert { list }.execute(db)
    return list.id
  }

  public static func tripListID(
    title: String,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> GroceryList.ID {
    if let list = try GroceryList.fetchAll(db).first(where: { $0.title == title }) {
      return list.id
    }
    return try addList(title: title, in: db, now: now, uuid: uuid)
  }

  public static func updateList(
    listID: GroceryList.ID,
    title: String,
    remindersListName: String? = nil,
    in db: Database,
    now: Date
  ) throws {
    guard var list = try GroceryList.find(listID).fetchOne(db) else {
      throw GroceryRepositoryError.listNotFound(listID)
    }
    guard let title = title.nonEmptyGroceryText else {
      throw GroceryRepositoryError.emptyListTitle
    }

    list.title = title
    list.remindersListName = remindersListName?.nonEmptyGroceryText
    list.dateModified = now
    try GroceryList.upsert { list }.execute(db)
  }

  public static func setDefaultList(
    listID: GroceryList.ID,
    in db: Database,
    now: Date
  ) throws {
    _ = try requireList(listID, in: db)

    for var list in try GroceryList.fetchAll(db) {
      let shouldBeDefault = list.id == listID
      guard list.isDefault != shouldBeDefault else { continue }
      list.isDefault = shouldBeDefault
      list.dateModified = now
      try GroceryList.upsert { list }.execute(db)
    }
  }

  @discardableResult
  public static func deleteList(
    listID: GroceryList.ID,
    in db: Database,
    now: Date
  ) throws -> GroceryList.ID {
    let list = try requireList(listID, in: db)
    let lists = try GroceryList.fetchAll(db).sorted(by: areGroceryListsInIncreasingOrder)
    guard lists.count > 1 else {
      throw GroceryRepositoryError.cannotDeleteOnlyList
    }

    try GroceryList.find(list.id).delete().execute(db)

    let remainingLists = try GroceryList.fetchAll(db).sorted(by: areGroceryListsInIncreasingOrder)
    if let defaultList = remainingLists.first(where: \.isDefault) {
      return defaultList.id
    }

    guard var promotedList = remainingLists.first else {
      throw GroceryRepositoryError.cannotDeleteOnlyList
    }
    promotedList.isDefault = true
    promotedList.dateModified = now
    try GroceryList.upsert { promotedList }.execute(db)
    return promotedList.id
  }

  @discardableResult
  public static func addCustomItem(
    title: String,
    itemID: GroceryItem.ID? = nil,
    sourceID: GroceryItemSource.ID? = nil,
    quantityText: String? = nil,
    unit: String? = nil,
    aisle: String? = nil,
    notes: String? = nil,
    sourceTitle: String = "Custom",
    ingredientText: String? = nil,
    groceryListID: GroceryList.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> GroceryItem.ID {
    _ = try requireList(groceryListID, in: db)
    guard let title = title.nonEmptyGroceryText else {
      throw GroceryRepositoryError.emptyItemTitle
    }

    let fixes = try IngredientNameFixes.load(in: db)
    let canonicalName = CanonicalIngredient.baseName(title)
    let item = GroceryItem(
      id: itemID ?? uuid(),
      groceryListID: groceryListID,
      title: title,
      canonicalName: canonicalName,
      quantityText: quantityText?.nonEmptyGroceryText,
      unit: unit?.nonEmptyGroceryText,
      aisle: aisle?.nonEmptyGroceryText ?? GroceryStoreArea.seed(for: canonicalName, fixes: fixes)?.title,
      notes: notes?.nonEmptyGroceryText,
      sortOrder: try nextItemSortOrder(groceryListID: groceryListID, in: db),
      dateCreated: now,
      dateModified: now
    )
    try GroceryItem.insert { item }.execute(db)
    try GroceryItemSource.insert {
      GroceryItemSource(
        id: sourceID ?? uuid(),
        groceryItemID: item.id,
        origin: .custom,
        sourceTitle: sourceTitle,
        ingredientText: ingredientText ?? title,
        dateCreated: now
      )
    }
    .execute(db)
    return item.id
  }

  public static func updatePurchasedState(
    itemID: GroceryItem.ID,
    isPurchased: Bool,
    in db: Database,
    now: Date
  ) throws {
    guard var item = try GroceryItem.find(itemID).fetchOne(db) else {
      throw GroceryRepositoryError.itemNotFound(itemID)
    }

    item.isPurchased = isPurchased
    item.purchasedAt = isPurchased ? now : nil
    item.dateModified = now
    try GroceryItem.upsert { item }.execute(db)
  }

  public static func deleteItem(
    itemID: GroceryItem.ID,
    in db: Database
  ) throws {
    guard try GroceryItem.find(itemID).fetchOne(db) != nil else {
      throw GroceryRepositoryError.itemNotFound(itemID)
    }
    try GroceryItem.find(itemID).delete().execute(db)
  }

  @discardableResult
  public static func clearPurchasedItems(
    groceryListID: GroceryList.ID,
    in db: Database
  ) throws -> Int {
    _ = try requireList(groceryListID, in: db)
    let items = try GroceryItem
      .where { $0.groceryListID.eq(groceryListID) }
      .fetchAll(db)
      .filter(\.isPurchased)

    for item in items {
      try GroceryItem.find(item.id).delete().execute(db)
    }
    return items.count
  }

  @discardableResult
  public static func clearAllItems(
    groceryListID: GroceryList.ID,
    in db: Database
  ) throws -> Int {
    _ = try requireList(groceryListID, in: db)
    let items = try GroceryItem
      .where { $0.groceryListID.eq(groceryListID) }
      .fetchAll(db)

    for item in items {
      try GroceryItem.find(item.id).delete().execute(db)
    }
    return items.count
  }

  public static func deleteSource(
    sourceID: GroceryItemSource.ID,
    in db: Database,
    now: Date
  ) throws {
    guard let source = try GroceryItemSource.find(sourceID).fetchOne(db) else {
      throw GroceryRepositoryError.sourceNotFound(sourceID)
    }
    guard try GroceryItem.find(source.groceryItemID).fetchOne(db) != nil else {
      throw GroceryRepositoryError.itemNotFound(source.groceryItemID)
    }

    try deleteGroceryItemSources([source], in: db, now: now)
  }

  public static func deleteContribution(
    containingSourceID sourceID: GroceryItemSource.ID,
    in db: Database,
    now: Date
  ) throws {
    guard let source = try GroceryItemSource.find(sourceID).fetchOne(db) else {
      throw GroceryRepositoryError.sourceNotFound(sourceID)
    }
    guard let item = try GroceryItem.find(source.groceryItemID).fetchOne(db) else {
      throw GroceryRepositoryError.itemNotFound(source.groceryItemID)
    }

    let contributionID = source.contributionID
    let itemsByID = Dictionary(uniqueKeysWithValues: try GroceryItem.fetchAll(db).map { ($0.id, $0) })
    let sourcesToDelete = try GroceryItemSource.fetchAll(db)
      .filter { candidate in
        candidate.contributionID == contributionID
          && itemsByID[candidate.groceryItemID]?.groceryListID == item.groceryListID
      }

    try deleteGroceryItemSources(sourcesToDelete, in: db, now: now)
  }

  static func addRecipeIngredients(
    recipe: Recipe,
    groceryListID: GroceryList.ID,
    source: GroceryItemSourceDraft,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    includedIngredientLineIDs: Set<GroceryIngredientLineID>? = nil
  ) throws -> [GroceryItem.ID] {
    let fixes = try IngredientNameFixes.load(in: db)
    let folded = try RecipeRepository.fetchDetailApplyingActiveVariation(recipeID: recipe.id, in: db)
    let detail = folded?.detail
    let sections: [IngredientSection]
    if let detail {
      sections = detail.ingredientSections
    } else {
      sections = try IngredientSection
        .where { $0.recipeID.eq(recipe.id) }
        .fetchAll(db)
    }
    let sectionsByID = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
    let allLines: [IngredientLine]
    if let detail {
      allLines = detail.ingredientLines
    } else {
      allLines = try IngredientLine
        .where { $0.recipeID.eq(recipe.id) }
        .fetchAll(db)
    }
    let lines = allLines
      .filter(\.isShoppableForGroceries)
      .filter { line in
        includedIngredientLineIDs?.contains(.recipe(line.id)) ?? true
      }
      .sorted { lhs, rhs in
        let lhsSectionSort = sectionsByID[lhs.sectionID]?.sortOrder ?? 0
        let rhsSectionSort = sectionsByID[rhs.sectionID]?.sortOrder ?? 0
        if lhsSectionSort != rhsSectionSort {
          return lhsSectionSort < rhsSectionSort
        }
        return lhs.sortOrder < rhs.sortOrder
      }

    guard !lines.isEmpty else {
      throw GroceryRepositoryError.noShoppableIngredients
    }

    let variationSubtitle = folded?.variation.map { variation in
      let repairSuffix = folded?.unresolvedAnchors.isEmpty == false ? " (needs repair)" : ""
      return "Variation: \(variation.name)\(repairSuffix)"
    }
    let sourceSubtitle = [source.sourceSubtitle, variationSubtitle]
      .compactMap { $0 }
      .joined(separator: " · ")
      .nonEmptyGroceryText
    let scale = try groceryScale(
      recipeID: recipe.id,
      menuItemID: source.menuItemID,
      mealPlanItemID: source.mealPlanItemID,
      in: db
    )
    var itemIDs: [GroceryItem.ID] = []
    var sortOrder = try nextItemSortOrder(groceryListID: groceryListID, in: db)
    for line in lines {
      let itemID = try addOrConsolidateGeneratedItem(
        GroceryGeneratedItemDraft(line: line, scale: scale, fixes: fixes),
        groceryListID: groceryListID,
        source: PendingGroceryItemSource(
          id: uuid(),
          origin: source.origin,
          recipeID: recipe.id,
          ingredientLineID: line.id,
          mealPlanItemID: source.mealPlanItemID,
          menuID: source.menuID,
          menuItemID: source.menuItemID,
          menuPlacementID: source.menuPlacementID,
          scheduledDate: source.scheduledDate,
          mealSlot: source.mealSlot,
          sourceTitle: source.sourceTitle ?? recipe.title,
          sourceSubtitle: sourceSubtitle,
          ingredientText: line.originalText,
          dateCreated: now
        ),
        sortOrder: &sortOrder,
        in: db,
        now: now,
        uuid: uuid,
        fixes: fixes
      )
      itemIDs.append(itemID)
    }

    return itemIDs
  }

  static func addOrConsolidateGeneratedItem(
    _ draft: GroceryGeneratedItemDraft,
    groceryListID: GroceryList.ID,
    source: PendingGroceryItemSource,
    sortOrder: inout Int,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    fixes: IngredientNameFixes
  ) throws -> GroceryItem.ID {
    if var item = try existingItemCompatibleWithGeneratedDraft(
      draft,
      groceryListID: groceryListID,
      fixes: fixes,
      in: db
    ) {
      if !draft.groceryAmount.parts.isEmpty {
        item.setGroceryAmount(item.groceryAmount.adding(draft.groceryAmount))
      }
      item.notes = try GroceryRepository.mergedNotes(
        for: item,
        withRecipeNotes: draft.notes,
        sources: try GroceryItemSource.where { $0.groceryItemID.eq(item.id) }.fetchAll(db),
        in: db
      )
      item.dateModified = now
      try GroceryItem.upsert { item }.execute(db)
      try insertSource(source, groceryItemID: item.id, in: db)
      return item.id
    }

    let item = GroceryItem(
      id: uuid(),
      groceryListID: groceryListID,
      title: draft.title,
      canonicalName: draft.canonicalName,
      quantity: draft.quantity,
      quantityText: draft.quantityText,
      unit: draft.unit,
      aisle: draft.aisle,
      notes: draft.notes,
      sortOrder: sortOrder,
      dateCreated: now,
      dateModified: now
    )
    try GroceryItem.insert { item }.execute(db)
    try insertSource(source, groceryItemID: item.id, in: db)
    sortOrder += 1
    return item.id
  }

  private static func insertSource(
    _ source: PendingGroceryItemSource,
    groceryItemID: GroceryItem.ID,
    in db: Database
  ) throws {
    try GroceryItemSource.insert {
      GroceryItemSource(
        id: source.id,
        groceryItemID: groceryItemID,
        origin: source.origin,
        recipeID: source.recipeID,
        ingredientLineID: source.ingredientLineID,
        noteIngredientID: source.noteIngredientID,
        mealPlanItemID: source.mealPlanItemID,
        menuID: source.menuID,
        menuItemID: source.menuItemID,
        menuPlacementID: source.menuPlacementID,
        scheduledDate: source.scheduledDate,
        mealSlot: source.mealSlot,
        sourceTitle: source.sourceTitle,
        sourceSubtitle: source.sourceSubtitle,
        ingredientText: source.ingredientText,
        dateCreated: source.dateCreated
      )
    }
    .execute(db)
  }

  private static func existingItemCompatibleWithGeneratedDraft(
    _ draft: GroceryGeneratedItemDraft,
    groceryListID: GroceryList.ID,
    fixes: IngredientNameFixes,
    in db: Database
  ) throws -> GroceryItem? {
    try GroceryItem
      .where { $0.groceryListID.eq(groceryListID) }
      .fetchAll(db)
      .filter { !$0.isPurchased }
      .sorted {
        if $0.sortOrder != $1.sortOrder {
          return $0.sortOrder < $1.sortOrder
        }
        return $0.id.uuidString < $1.id.uuidString
      }
      .first { item in
        GroceryRepository.canConsolidate(item, with: draft, fixes: fixes)
      }
  }

  static func requireList(_ listID: GroceryList.ID, in db: Database) throws -> GroceryList {
    guard let list = try GroceryList.find(listID).fetchOne(db) else {
      throw GroceryRepositoryError.listNotFound(listID)
    }
    return list
  }

  static func requireRecipe(_ recipeID: Recipe.ID, in db: Database) throws -> Recipe {
    guard let recipe = try Recipe.find(recipeID).fetchOne(db) else {
      throw GroceryRepositoryError.recipeNotFound(recipeID)
    }
    return recipe
  }

  static func requireMenu(_ menuID: Menu.ID, in db: Database) throws -> Menu {
    guard let menu = try Menu.find(menuID).fetchOne(db) else {
      throw GroceryRepositoryError.menuNotFound(menuID)
    }
    return menu
  }

  static func requireMenuPlacement(
    _ placementID: MenuPlacement.ID,
    in db: Database
  ) throws -> MenuPlacement {
    guard let placement = try MenuPlacement.find(placementID).fetchOne(db) else {
      throw GroceryRepositoryError.menuPlacementNotFound(placementID)
    }
    return placement
  }

  static func requireMealPlanItem(
    _ itemID: MealPlanItem.ID,
    in db: Database
  ) throws -> MealPlanItem {
    guard let item = try MealPlanItem.find(itemID).fetchOne(db) else {
      throw GroceryRepositoryError.mealPlanItemNotFound(itemID)
    }
    return item
  }

  private static func nextListSortOrder(in db: Database) throws -> Int {
    (try GroceryList.fetchAll(db).map(\.sortOrder).max() ?? -1) + 1
  }

  static func nextItemSortOrder(
    groceryListID: GroceryList.ID,
    in db: Database
  ) throws -> Int {
    let items = try GroceryItem
      .where { $0.groceryListID.eq(groceryListID) }
      .fetchAll(db)
    return (items.map(\.sortOrder).max() ?? -1) + 1
  }
}

public enum PantryRepository {
  @discardableResult
  public static func replaceItems(
    titles: [String],
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> [PantryItem.ID] {
    try PantryItem.delete().execute(db)
    return try addItems(titles, in: db, now: now, uuid: uuid)
  }

  @discardableResult
  public static func resetToDefaults(
    in db: Database,
    now: Date
  ) throws -> [PantryItem.ID] {
    let fixes = try IngredientNameFixes.load(in: db)
    let stapleTitles = uniquePantryTitles(GroceryPantryAssumptions.defaultStaples, fixes: fixes)
    let stapleRows = try stapleTitles.enumerated().compactMap { sortOrder, title -> PantryItem? in
      guard let canonicalName = fixes.canonicalName(title) else { return nil }
      let id = DeterministicID.pantryStaple(canonicalName: canonicalName)
      let existingItem = try PantryItem.find(id).fetchOne(db)
      return PantryItem(
        id: id,
        title: title,
        notes: nil,
        isUnlimited: true,
        thresholdQuantity: nil,
        thresholdUnit: nil,
        sortOrder: sortOrder,
        dateCreated: existingItem?.dateCreated ?? now,
        dateModified: now
      )
    }

    let stapleIDs = Set(stapleRows.map(\.id))
    let obsoleteIDs = try PantryItem.fetchAll(db)
      .map(\.id)
      .filter { !stapleIDs.contains($0) }
    for obsoleteID in obsoleteIDs {
      try PantryItem.find(obsoleteID).delete().execute(db)
    }

    for staple in stapleRows {
      try PantryItem.upsert { staple }.execute(db)
    }
    return stapleRows.map(\.id)
  }

  @discardableResult
  public static func addItem(
    title: String,
    notes: String? = nil,
    policy: PantryPolicy? = nil,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> PantryItem.ID {
    try addItem(
      title: title,
      notes: notes,
      policy: policy,
      in: db,
      now: now,
      uuid: uuid,
      fixes: IngredientNameFixes.load(in: db)
    )
  }

  static func addItem(
    title: String,
    notes: String? = nil,
    policy: PantryPolicy? = nil,
    in db: Database,
    now: Date,
    uuid: () -> UUID,
    fixes: IngredientNameFixes
  ) throws -> PantryItem.ID {
    guard let title = title.nonEmptyGroceryText else {
      throw GroceryRepositoryError.emptyPantryItemTitle
    }

    if var existingItem = try pantryItem(matching: title, fixes: fixes, in: db) {
      let notes = notes?.nonEmptyGroceryText
      var didChange = false
      if let notes, existingItem.notes != notes {
        existingItem.notes = notes
        didChange = true
      }
      if let storageValues = policy?.storageValues,
         existingItem.isUnlimited != storageValues.isUnlimited
          || existingItem.thresholdQuantity != storageValues.thresholdQuantity
          || existingItem.thresholdUnit != storageValues.thresholdUnit {
        existingItem.isUnlimited = storageValues.isUnlimited
        existingItem.thresholdQuantity = storageValues.thresholdQuantity
        existingItem.thresholdUnit = storageValues.thresholdUnit
        didChange = true
      }
      if didChange {
        existingItem.dateModified = now
        try PantryItem.upsert { existingItem }.execute(db)
      }
      return existingItem.id
    }

    let storageValues = (policy ?? .unlimited).storageValues
    let item = PantryItem(
      id: uuid(),
      title: title,
      notes: notes?.nonEmptyGroceryText,
      isUnlimited: storageValues.isUnlimited,
      thresholdQuantity: storageValues.thresholdQuantity,
      thresholdUnit: storageValues.thresholdUnit,
      sortOrder: try nextPantrySortOrder(in: db),
      dateCreated: now,
      dateModified: now
    )
    try PantryItem.insert { item }.execute(db)
    return item.id
  }

  public static func updateItem(
    itemID: PantryItem.ID,
    title: String,
    notes: String? = nil,
    policy: PantryPolicy,
    in db: Database,
    now: Date
  ) throws {
    let fixes = try IngredientNameFixes.load(in: db)
    guard var item = try PantryItem.find(itemID).fetchOne(db) else {
      throw GroceryRepositoryError.pantryItemNotFound(itemID)
    }
    guard let title = title.nonEmptyGroceryText else {
      throw GroceryRepositoryError.emptyPantryItemTitle
    }

    if let existingItem = try pantryItem(matching: title, fixes: fixes, in: db),
       existingItem.id != itemID {
      try PantryItem.find(itemID).delete().execute(db)
      return
    }

    item.title = title
    item.notes = notes?.nonEmptyGroceryText
    let storageValues = policy.storageValues
    item.isUnlimited = storageValues.isUnlimited
    item.thresholdQuantity = storageValues.thresholdQuantity
    item.thresholdUnit = storageValues.thresholdUnit
    item.dateModified = now
    try PantryItem.upsert { item }.execute(db)
  }

  public static func deleteItem(
    itemID: PantryItem.ID,
    in db: Database
  ) throws {
    guard try PantryItem.find(itemID).fetchOne(db) != nil else {
      throw GroceryRepositoryError.pantryItemNotFound(itemID)
    }
    try PantryItem.find(itemID).delete().execute(db)
  }

  @discardableResult
  private static func addItems(
    _ titles: [String],
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> [PantryItem.ID] {
    let fixes = try IngredientNameFixes.load(in: db)
    var itemIDs: [PantryItem.ID] = []
    for title in uniquePantryTitles(titles, fixes: fixes) {
      itemIDs.append(
        try addItem(
          title: title,
          in: db,
          now: now,
          uuid: uuid,
          fixes: fixes
        )
      )
    }
    return itemIDs
  }

  private static func pantryItem(
    matching title: String,
    fixes: IngredientNameFixes,
    in db: Database
  ) throws -> PantryItem? {
    try canonicalPantryItem(matching: title, fixes: fixes, in: db)
  }

  private static func nextPantrySortOrder(in db: Database) throws -> Int {
    (try PantryItem.fetchAll(db).map(\.sortOrder).max() ?? -1) + 1
  }

  private static func uniquePantryTitles(_ titles: [String], fixes: IngredientNameFixes) -> [String] {
    var seen: Set<String> = []
    var uniqueTitles: [String] = []
    for title in titles {
      guard let title = title.nonEmptyGroceryText,
            let key = fixes.canonicalName(title),
            !seen.contains(key)
      else { continue }
      seen.insert(key)
      uniqueTitles.append(title)
    }
    return uniqueTitles
  }
}

public enum GroceryRepositoryError: Error, Equatable, Sendable {
  case cannotDeleteOnlyList
  case emptyItemTitle
  case emptyListTitle
  case emptyPantryItemTitle
  case itemNotFound(GroceryItem.ID)
  case listNotFound(GroceryList.ID)
  case mealPlanItemHasNoRecipe(MealPlanItem.ID)
  case mealPlanItemNotFound(MealPlanItem.ID)
  case menuItemHasNoRecipe(MenuItem.ID)
  case menuItemNotFound(MenuItem.ID)
  case menuNotFound(Menu.ID)
  case menuPlacementNotFound(MenuPlacement.ID)
  case noShoppableIngredients
  case pantryItemNotFound(PantryItem.ID)
  case recipeNotFound(Recipe.ID)
  case sourceNotFound(GroceryItemSource.ID)
}

private func deleteGroceryItemSources(
  _ sources: [GroceryItemSource],
  in db: Database,
  now: Date
) throws {
  for source in sources {
    try GroceryItemSource.find(source.id).delete().execute(db)
  }

  for itemID in Set(sources.map(\.groceryItemID)) {
    guard var item = try GroceryItem.find(itemID).fetchOne(db) else { continue }
    let remainingSources = try GroceryItemSource
      .where { $0.groceryItemID.eq(item.id) }
      .fetchAll(db)
      .sorted(by: areGroceryItemSourcesInIncreasingOrder)

    guard !remainingSources.isEmpty else {
      try GroceryItem.find(item.id).delete().execute(db)
      continue
    }

    let amounts = try remainingSources.map { try generatedAmount(for: $0, in: db) }
    let total = amounts.compactMap { $0 }.reduce(GroceryAmount(quantity: nil, quantityText: nil, unit: nil)) {
      $0.adding($1)
    }
    if amounts.allSatisfy({ $0 != nil }) || item.hasCombinedGroceryAmount {
      item.setGroceryAmount(total)
    } else {
      item.quantity = nil
      item.quantityText = nil
      item.unit = nil
    }
    item.dateModified = now
    try GroceryItem.upsert { item }.execute(db)
  }
}

struct GroceryItemSourceDraft {
  var origin: GroceryItemOrigin
  var mealPlanItemID: MealPlanItem.ID? = nil
  var menuID: Menu.ID? = nil
  var menuItemID: MenuItem.ID? = nil
  var menuPlacementID: MenuPlacement.ID? = nil
  var scheduledDate: Date? = nil
  var mealSlot: MealPlanItemSlot? = nil
  var sourceTitle: String? = nil
  var sourceSubtitle: String? = nil
}

struct PendingGroceryItemSource {
  var id: UUID
  var origin: GroceryItemOrigin
  var recipeID: Recipe.ID? = nil
  var ingredientLineID: IngredientLine.ID? = nil
  var noteIngredientID: UUID? = nil
  var mealPlanItemID: MealPlanItem.ID? = nil
  var menuID: Menu.ID? = nil
  var menuItemID: MenuItem.ID? = nil
  var menuPlacementID: MenuPlacement.ID? = nil
  var scheduledDate: Date? = nil
  var mealSlot: MealPlanItemSlot? = nil
  var sourceTitle: String? = nil
  var sourceSubtitle: String? = nil
  var ingredientText: String? = nil
  var dateCreated: Date
}

private func areGroceryListRowsInIncreasingOrder(
  _ lhs: GroceryListRowData,
  _ rhs: GroceryListRowData
) -> Bool {
  areGroceryListsInIncreasingOrder(lhs.list, rhs.list)
}

private func areGroceryListsInIncreasingOrder(_ lhs: GroceryList, _ rhs: GroceryList) -> Bool {
  if lhs.sortOrder != rhs.sortOrder {
    return lhs.sortOrder < rhs.sortOrder
  }
  if lhs.dateCreated != rhs.dateCreated { return lhs.dateCreated < rhs.dateCreated }
  return lhs.id.uuidString < rhs.id.uuidString
}

private func areGroceryItemRowsInIncreasingOrder(
  _ lhs: GroceryItemRowData,
  _ rhs: GroceryItemRowData,
  keys: [GroceryItem.ID: String]
) -> Bool {
  if lhs.item.groceryListID != rhs.item.groceryListID {
    return lhs.item.groceryListID.uuidString < rhs.item.groceryListID.uuidString
  }
  if lhs.item.isPurchased != rhs.item.isPurchased {
    return !lhs.item.isPurchased
  }
  let keyComparison = (keys[lhs.id] ?? lhs.item.title).localizedStandardCompare(keys[rhs.id] ?? rhs.item.title)
  if keyComparison != .orderedSame { return keyComparison == .orderedAscending }
  let titleComparison = lhs.item.title.localizedStandardCompare(rhs.item.title)
  if titleComparison != .orderedSame {
    return titleComparison == .orderedAscending
  }
  if lhs.item.sortOrder != rhs.item.sortOrder {
    return lhs.item.sortOrder < rhs.item.sortOrder
  }
  return lhs.item.id.uuidString < rhs.item.id.uuidString
}

private func areGroceryItemSourcesInIncreasingOrder(
  _ lhs: GroceryItemSource,
  _ rhs: GroceryItemSource
) -> Bool {
  if lhs.dateCreated != rhs.dateCreated {
    return lhs.dateCreated < rhs.dateCreated
  }
  return lhs.id.uuidString < rhs.id.uuidString
}

private func arePantryItemsInIncreasingOrder(_ lhs: PantryItem, _ rhs: PantryItem) -> Bool {
  let titleComparison = lhs.title.localizedStandardCompare(rhs.title)
  if titleComparison != .orderedSame {
    return titleComparison == .orderedAscending
  }
  if lhs.sortOrder != rhs.sortOrder {
    return lhs.sortOrder < rhs.sortOrder
  }
  return lhs.id.uuidString < rhs.id.uuidString
}

func areMenuItemsInIncreasingOrder(_ lhs: MenuItem, _ rhs: MenuItem) -> Bool {
  if lhs.dayOffset != rhs.dayOffset {
    return lhs.dayOffset < rhs.dayOffset
  }
  if lhs.mealSlot.sortOrder != rhs.mealSlot.sortOrder {
    return lhs.mealSlot.sortOrder < rhs.mealSlot.sortOrder
  }
  if lhs.sortOrder != rhs.sortOrder {
    return lhs.sortOrder < rhs.sortOrder
  }
  return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
}

private extension GroceryItem {
  var measure: Measure? {
    quantity.map { Measure(quantity: $0, unit: unit) }
  }
}

public extension IngredientLine {
  var isShoppableForGroceries: Bool {
    !doNotShop && !isHeader && !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

private func generatedAmount(for source: GroceryItemSource, in db: Database) throws -> GroceryAmount? {
  if source.origin == .custom {
    guard let text = source.ingredientText, let parsed = GroceryRapidAddItem(line: text),
          let quantityText = parsed.quantityText
    else { return nil }
    return GroceryAmount(quantity: nil, quantityText: quantityText, unit: parsed.unit)
  }
  let line: GroceryIngredientLine?
  if let lineID = source.ingredientLineID {
    line = try IngredientLine.find(lineID).fetchOne(db).map(GroceryIngredientLine.init)
  } else if source.noteIngredientID != nil {
    line = try NoteIngredientRepository.groceryLine(for: source, in: db)
  } else {
    line = nil
  }
  guard let line else { return nil }
  let scale = try groceryScale(
    recipeID: source.recipeID, menuItemID: source.menuItemID, mealPlanItemID: source.mealPlanItemID, in: db
  )
  let amount = GroceryGeneratedItemDraft(line: line, scale: scale, fixes: try IngredientNameFixes.load(in: db))
  return amount.groceryAmount.parts.isEmpty ? nil : amount.groceryAmount
}

func groceryScale(
  recipeID: Recipe.ID?,
  menuItemID: MenuItem.ID?,
  mealPlanItemID: MealPlanItem.ID?,
  in db: Database
) throws -> Double {
  if let menuItemID,
     let scale = try MenuItem.find(menuItemID).fetchOne(db)?.scale {
    return scale
  }
  if let mealPlanItemID,
     let scale = try MealPlanItem.find(mealPlanItemID).fetchOne(db)?.scale {
    return scale
  }
  if let recipeID,
     let scale = try Recipe.find(recipeID).fetchOne(db)?.viewScale {
    return scale
  }
  return 1.0
}
