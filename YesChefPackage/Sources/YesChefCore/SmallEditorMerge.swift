import Foundation
import SQLiteData

private func edited<Value: Equatable>(_ form: Value, _ opened: Value, _ current: Value) -> Value {
  form == opened ? current : form
}

private func clean(_ text: String?) -> String? {
  guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
  return text
}

extension GroceryRepository {
  public static func updateList(opened: GroceryList, title: String, remindersListName: String?, in db: Database, now: Date) throws {
    guard let current = try GroceryList.find(opened.id).fetchOne(db) else {
      throw GroceryRepositoryError.listNotFound(opened.id)
    }
    let title = edited(clean(title), clean(opened.title), clean(current.title))
    let reminders = edited(clean(remindersListName), clean(opened.remindersListName), clean(current.remindersListName))
    guard title != clean(current.title) || reminders != clean(current.remindersListName) else { return }
    try updateList(listID: opened.id, title: title ?? "", remindersListName: reminders, in: db, now: now)
  }

  public static func updateItem(
    opened: GroceryItem, title: String, quantityText: String?, unit: String?, aisle: String?, notes: String?,
    in db: Database, now: Date, uuid: () -> UUID
  ) throws {
    guard let current = try GroceryItem.find(opened.id).fetchOne(db) else {
      throw GroceryRepositoryError.itemNotFound(opened.id)
    }
    let title = edited(clean(title), clean(opened.title), clean(current.title))
    let amountChanged = clean(quantityText) != clean(opened.quantityText) || clean(unit) != clean(opened.unit)
    let amount = amountChanged ? clean(quantityText) : current.quantityText
    let unit = amountChanged ? clean(unit) : current.unit
    let aisleChanged = clean(aisle) != clean(opened.aisle)
    let aisle = aisleChanged ? clean(aisle) : current.aisle
    let notes = edited(clean(notes), clean(opened.notes), clean(current.notes))
    guard title != clean(current.title) || amount != current.quantityText || unit != current.unit
      || aisle != current.aisle || notes != clean(current.notes) else { return }
    var result = current
    guard let title else { throw GroceryRepositoryError.emptyItemTitle }
    if title != current.title {
      result.title = title
      result.canonicalName = CanonicalIngredient.baseName(title)
    }
    if amountChanged && (amount != current.quantityText || unit != current.unit) {
      result.quantity = nil
    }
    result.quantityText = amount
    result.unit = unit
    result.aisle = aisle
    result.notes = notes
    result.dateModified = now
    try GroceryItem.upsert { result }.execute(db)
    if aisleChanged, aisle != current.aisle, let aisle {
      try GroceryStoreAreaCache.applyUserCorrection(
        canonicalName: result.canonicalName ?? CanonicalIngredient.baseName(result.title), area: aisle,
        in: db, now: now, uuid: uuid
      )
    }
  }
}

extension PantryRepository {
  public static func updateItem(opened: PantryItem, title: String, notes: String?, policy: PantryPolicy, in db: Database, now: Date) throws {
    guard let current = try PantryItem.find(opened.id).fetchOne(db) else {
      throw GroceryRepositoryError.pantryItemNotFound(opened.id)
    }
    let title = edited(clean(title), clean(opened.title), clean(current.title))
    let notes = edited(clean(notes), clean(opened.notes), clean(current.notes))
    let policy = edited(policy, opened.policy, current.policy)
    guard title != clean(current.title) || notes != clean(current.notes) || policy != current.policy else { return }
    try updateItem(itemID: opened.id, title: title ?? "", notes: notes, policy: policy, in: db, now: now)
  }
}

extension MenuRepository {
  public static func updateMenu(opened: Menu, title: String, notes: String?, dayCount: Int, in db: Database, now: Date) throws {
    guard let current = try Menu.find(opened.id).fetchOne(db) else {
      throw MenuRepositoryError.menuNotFound(opened.id)
    }
    let title = edited(clean(title), clean(opened.title), clean(current.title))
    let notes = edited(clean(notes), clean(opened.notes), clean(current.notes))
    let days = edited(dayCount, opened.dayCount, current.dayCount)
    if title != clean(current.title) || notes != clean(current.notes) {
      try updateMenu(menuID: opened.id, title: title ?? "", notes: notes, in: db, now: now)
    }
    if days != current.dayCount { try updateMenuDayCount(menuID: opened.id, dayCount: days, in: db, now: now) }
  }
}

extension RecipeServeWithRepository {
  public static func update(opened: RecipeServeWith, title: String, note: String?, in db: Database, now: Date) throws {
    guard let current = try RecipeServeWith.find(opened.id).fetchOne(db) else { return }
    let title = edited(clean(title), clean(opened.title), clean(current.title))
    let note = edited(clean(note), clean(opened.note), clean(current.note))
    guard title != clean(current.title) || note != clean(current.note) else { return }
    try update(id: opened.id, title: title ?? "", note: note, in: db, now: now)
  }
}

extension CategoryRepository {
  public static func updateCategory(opened: Category, name: String, facetID: Facet.ID?, parentCategoryID: Category.ID?, in db: Database) throws {
    guard let current = try Category.find(opened.id).fetchOne(db) else {
      try updateCategory(categoryID: opened.id, name: name, facetID: facetID, parentCategoryID: parentCategoryID, in: db)
      return
    }
    let name = edited(clean(name), clean(opened.name), clean(current.name))
    let moved = facetID != opened.facetID || parentCategoryID != opened.parentCategoryID
    let facet = moved ? facetID : current.facetID
    let parent = moved ? parentCategoryID : current.parentCategoryID
    guard name != clean(current.name) || facet != current.facetID || parent != current.parentCategoryID else { return }
    try updateCategory(categoryID: opened.id, name: name ?? "", facetID: facet, parentCategoryID: parent, in: db)
  }
}

extension PrepPlanStepRepository {
  public static func update(opened: PrepPlanStepRecord, draft: PrepPlanStep, in db: Database, now: Date) throws {
    guard let current = try PrepPlanStepRecord.find(opened.id).fetchOne(db) else { return }
    let before = PrepPlanStep(opened)
    let latest = PrepPlanStep(current)
    let result = PrepPlanStep(
      session: edited(clean(draft.session) ?? "", clean(before.session) ?? "", latest.session),
      task: edited(clean(draft.task) ?? "", clean(before.task) ?? "", latest.task),
      serves: edited(clean(draft.serves), clean(before.serves), clean(latest.serves)),
      makeAheadWindow: edited(clean(draft.makeAheadWindow), clean(before.makeAheadWindow), clean(latest.makeAheadWindow)),
      timeOfDay: edited(draft.timeOfDay, before.timeOfDay, latest.timeOfDay),
      sourceDish: edited(draft.sourceDish, before.sourceDish, latest.sourceDish),
      workDayOffset: edited(draft.workDayOffset, before.workDayOffset, latest.workDayOffset)
    )
    guard result != latest else { return }
    try update(id: opened.id, session: result.session, task: result.task, serves: result.serves,
      makeAheadWindow: result.makeAheadWindow, timeOfDay: result.timeOfDay, sourceDish: result.sourceDish,
      workDayOffset: result.workDayOffset, in: db, now: now)
  }
}

extension CalendarPrepRepository {
  public static func update(opened: CalendarPrepStepRecord, draft: CalendarPrepStep, in db: Database) throws {
    guard let current = try CalendarPrepStepRecord.find(opened.id).fetchOne(db) else { return }
    let before = CalendarPrepStep(opened)
    let latest = CalendarPrepStep(current)
    let result = CalendarPrepStep(
      workDate: edited(draft.workDate, before.workDate, latest.workDate),
      session: edited(clean(draft.session) ?? "", clean(before.session) ?? "", latest.session),
      task: edited(clean(draft.task) ?? "", clean(before.task) ?? "", latest.task),
      serves: edited(clean(draft.serves), clean(before.serves), clean(latest.serves)),
      makeAheadWindow: edited(clean(draft.makeAheadWindow), clean(before.makeAheadWindow), clean(latest.makeAheadWindow)),
      timeOfDay: edited(draft.timeOfDay, before.timeOfDay, latest.timeOfDay),
      sourceDish: edited(draft.sourceDish, before.sourceDish, latest.sourceDish)
    )
    guard result != latest else { return }
    try update(id: opened.id, draft: result, in: db)
  }
}

extension WorkbenchRepository {
  public static func updateLogEntry(opened: WorkbenchLogEntry, draft: WorkbenchLogEntryDraft, in db: Database, now: Date) throws {
    guard let current = try WorkbenchLogEntry.find(opened.id).fetchOne(db) else {
      throw WorkbenchRepositoryError.logEntryNotFound(opened.id)
    }
    let typedEdit = clean(draft.hypothesis) != clean(opened.hypothesis)
      || clean(draft.change) != clean(opened.change) || clean(draft.rationale) != clean(opened.rationale)
    let formComplete = [draft.hypothesis, draft.change, draft.rationale].allSatisfy { clean($0) != nil }
    let currentComplete = current.kind == .experiment
      && [current.hypothesis, current.change, current.rationale].allSatisfy { clean($0) != nil }
    let restoreExperiment = draft.kind == .experiment && formComplete && typedEdit && !currentComplete
    let result = WorkbenchLogEntryDraft(
      kind: restoreExperiment ? .experiment : edited(draft.kind, opened.kind, current.kind),
      body: edited(clean(draft.body) ?? "", clean(opened.body) ?? "", clean(current.body) ?? ""),
      hypothesis: restoreExperiment ? clean(draft.hypothesis) : edited(clean(draft.hypothesis), clean(opened.hypothesis), clean(current.hypothesis)),
      change: restoreExperiment ? clean(draft.change) : edited(clean(draft.change), clean(opened.change), clean(current.change)),
      rationale: restoreExperiment ? clean(draft.rationale) : edited(clean(draft.rationale), clean(opened.rationale), clean(current.rationale)),
      outcome: edited(clean(draft.outcome), clean(opened.outcome), clean(current.outcome)),
      relatedRecipeID: edited(draft.relatedRecipeID, opened.relatedRecipeID, current.relatedRecipeID)
    )
    let latest = WorkbenchLogEntryDraft(kind: current.kind, body: current.body, hypothesis: current.hypothesis,
      change: current.change, rationale: current.rationale, outcome: current.outcome, relatedRecipeID: current.relatedRecipeID)
    guard result != latest else { return }
    try updateLogEntry(entryID: opened.id, draft: result, in: db, now: now)
  }
}

private enum DishSelection: Equatable {
  case recipe(Recipe.ID)
  case text(MealPlanItemKind, String)

  init(kind: MealPlanItemKind, recipeID: Recipe.ID?, title: String) {
    if kind == .recipe, let recipeID { self = .recipe(recipeID) }
    // The editors show a reservation as a note, so that alone isn't an edit.
    else { self = .text(kind == .reservation ? .note : kind, title.trimmingCharacters(in: .whitespacesAndNewlines)) }
  }
}

private protocol DishRow {
  var kind: MealPlanItemKind { get set }
  var recipeID: Recipe.ID? { get set }
  var title: String { get set }
  var notes: String? { get set }
}

extension MenuItem: DishRow {}
extension MealPlanItem: DishRow {}

private func mergeDish<Row: DishRow>(
  _ current: Row, opened: Row, kind: MealPlanItemKind, recipeID: Recipe.ID?, title: String,
  notes: String?, ingredients: String, openedIngredients: String, parent: NoteIngredientParent,
  in db: Database
) throws -> (Row, String?) {
  let before = DishSelection(kind: opened.kind, recipeID: opened.recipeID, title: opened.title)
  let form = DishSelection(kind: kind, recipeID: recipeID, title: title)
  let latest = DishSelection(kind: current.kind, recipeID: current.recipeID, title: current.title)
  let normalize: (String) -> String = { text in
    text.split(whereSeparator: \.isNewline).compactMap { clean(String($0)) }.joined(separator: "\n")
  }
  let ingredients = normalize(ingredients)
  let openedIngredients = normalize(openedIngredients)
  let linesChanged = ingredients != openedIngredients
  let selection = form != before || (linesChanged && kind != .recipe && current.kind == .recipe) ? form : latest
  var result = current
  if selection != latest {
    switch selection {
    case let .recipe(id):
      guard let recipe = try Recipe.find(id).fetchOne(db), !recipe.archived else {
        throw SmallEditorError.recipeNotFound(id)
      }
      result.kind = .recipe
      result.recipeID = id
      result.title = recipe.title
    case let .text(kind, title):
      guard !title.isEmpty else { throw SmallEditorError.emptyTitle }
      result.kind = kind
      result.recipeID = nil
      result.title = title
    }
  }
  if linesChanged && result.kind == .reservation { result.kind = .note }
  result.notes = edited(clean(notes), clean(opened.notes), clean(current.notes))
  var pendingLines: String?
  if result.kind == .recipe {
    if current.kind != .recipe { try NoteIngredientRepository.delete(for: parent, in: db) }
  } else if linesChanged || current.kind == .recipe && result.kind != current.kind {
    let currentLines = current.kind == .recipe ? "" : try NoteIngredientRepository.lines(for: parent, in: db)
      .map(\.originalText).joined(separator: "\n")
    let merged = current.kind == .recipe ? ingredients : mergeText(ingredients, openedIngredients, currentLines, separator: "\n")
    if merged != currentLines { pendingLines = merged }
  }
  return (result, pendingLines)
}

public enum SmallEditorError: Error, Equatable, Sendable {
  case recipeNotFound(Recipe.ID)
  case emptyTitle
}

extension MenuRepository {
  public static func saveItem(
    opened: MenuItem, kind: MealPlanItemKind, recipeID: Recipe.ID?, title: String,
    dayOffset: Int, mealSlot: MealPlanItemSlot, notes: String?, ingredients: String, openedIngredients: String,
    in db: Database, now: Date, uuid: () -> UUID
  ) throws {
    guard let current = try MenuItem.find(opened.id).fetchOne(db) else {
      throw MenuRepositoryError.menuItemNotFound(opened.id)
    }
    var (result, lines) = try mergeDish(current, opened: opened, kind: kind, recipeID: recipeID, title: title,
      notes: notes, ingredients: ingredients, openedIngredients: openedIngredients, parent: .menu(opened.id), in: db)
    result.dayOffset = edited(dayOffset, opened.dayOffset, current.dayOffset)
    result.mealSlot = edited(mealSlot, opened.mealSlot, current.mealSlot)
    if result.dayOffset != current.dayOffset || result.mealSlot != current.mealSlot {
      guard let menu = try Menu.find(current.menuID).fetchOne(db) else { throw MenuRepositoryError.menuNotFound(current.menuID) }
      guard (0..<menu.dayCount).contains(result.dayOffset) else { throw MenuRepositoryError.invalidDayOffset(result.dayOffset) }
      result.sortOrder = try nextSortOrder(menuID: current.menuID, dayOffset: result.dayOffset, mealSlot: result.mealSlot, in: db)
    }
    guard result != current || lines != nil else { return }
    result.dateModified = now
    try MenuItem.upsert { result }.execute(db)
    if let lines { try NoteIngredientRepository.save(lines, for: .menu(opened.id), in: db, uuid: uuid) }
  }
}

extension MealCalendarRepository {
  public static func saveItem(
    opened: MealPlanItem, kind: MealPlanItemKind, recipeID: Recipe.ID?, title: String,
    on date: Date, mealSlot: MealPlanItemSlot, notes: String?, ingredients: String, openedIngredients: String,
    in db: Database, now: Date, uuid: () -> UUID
  ) throws {
    guard let current = try MealPlanItem.find(opened.id).fetchOne(db) else {
      throw MealCalendarRepositoryError.itemNotFound(opened.id)
    }
    var (result, lines) = try mergeDish(current, opened: opened, kind: kind, recipeID: recipeID, title: title,
      notes: notes, ingredients: ingredients, openedIngredients: openedIngredients, parent: .mealPlan(opened.id), in: db)
    let calendar = Calendar.current
    let unchangedDate = date == opened.scheduledDate || date == calendar.startOfDay(for: opened.scheduledDate)
    result.scheduledDate = unchangedDate ? current.scheduledDate : date
    result.mealSlot = edited(mealSlot, opened.mealSlot, current.mealSlot)
    if result.mealSlot != current.mealSlot && unchangedDate && current.scheduledDate == opened.scheduledDate {
      result.scheduledDate = calendar.startOfDay(for: current.scheduledDate)
    }
    if result.scheduledDate != current.scheduledDate || result.mealSlot != current.mealSlot {
      let start = calendar.startOfDay(for: result.scheduledDate)
      let end = calendar.dateInterval(of: .day, for: result.scheduledDate)?.end ?? start.addingTimeInterval(86_400)
      let rows = try MealPlanItem.where {
        $0.scheduledDate.gte(start) && $0.scheduledDate.lt(end) && $0.mealSlot.eq(result.mealSlot)
      }.fetchAll(db)
      result.sortOrder = (rows.map(\.sortOrder).max() ?? -1) + 1
    }
    guard result != current || lines != nil else { return }
    result.dateModified = now
    try MealPlanItem.upsert { result }.execute(db)
    if let lines { try NoteIngredientRepository.save(lines, for: .mealPlan(opened.id), in: db, uuid: uuid) }
  }
}
