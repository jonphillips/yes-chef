import CloudSyncKit
import CloudSyncTestSupport
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

@Suite
struct SyncGuardTests {
  @Test func tablesMatchTheSyncConfiguration() throws {
    let database = try syncTestDatabase()
    let engine = try YesChefCloudSync.makeSyncEngine(for: database, startImmediately: false)
    #expect(SyncWriteGuard(engine: engine).tables == YesChefCloudSync.syncedTables.recordTypes.sorted())
  }

  @Test func deletingAndReinsertingAGroceryItemThrows() throws {
    let database = try syncTestDatabase()
    let now = Date()
    let item = try database.write { db in
      let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { UUID() })
      let item = GroceryItem(id: UUID(), groceryListID: list, title: "Onion", sortOrder: 0, dateCreated: now, dateModified: now)
      try GroceryItem.insert { item }.execute(db)
      return item
    }
    #expect(throws: DatabaseError.self) {
      try database.write { db in
        try GroceryItem.find(item.id).delete().execute(db)
        try GroceryItem.insert { item }.execute(db)
      }
    }
    #expect(try database.read { try GroceryItem.find(item.id).fetchOne($0) } != nil)
  }

  enum Form: CaseIterable, Sendable {
    case menuDish, menuNote, calendarDish, calendarNote, grocery
    case menu, groceryList, pantry, menuPrep, calendarPrep, serveWith, category, workbench, variation
  }

  enum Opened {
    case menu(MenuItem)
    case calendar(MealPlanItem)
    case grocery(GroceryItem)
  }

  @Test(arguments: Form.allCases)
  func openingAndSavingKeepsOtherDeviceChanges(_ form: Form) throws {
    if ![Form.menuDish, .menuNote, .calendarDish, .calendarNote, .grocery].contains(form) {
      try openingAndSavingOtherEditors(form)
      return
    }
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    let tomorrow = now.addingTimeInterval(86_400)
    let (first, second, item) = try database.write { db in
      let first = try RecipeRepository.save(draft: RecipeEditorDraft(title: "First"), in: db, now: now, uuid: { UUID() })
      let second = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Second"), in: db, now: now, uuid: { UUID() })
      let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 7, in: db, now: now, uuid: { UUID() })
      let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { UUID() })
      let item: UUID
      switch form {
      case .menuDish:
        item = try MenuRepository.addRecipeItem(menuID: menu, recipeID: first, dayOffset: 0, mealSlot: .dinner,
          notes: nil, in: db, now: now, uuid: { UUID() })
      case .menuNote:
        item = try MenuRepository.addNoteItem(menuID: menu, title: "First", notes: nil, dayOffset: 0,
          mealSlot: .dinner, in: db, now: now, uuid: { UUID() })
        try NoteIngredientRepository.save("1 onion", for: .menu(item), in: db, uuid: { UUID() })
      case .calendarDish:
        item = try MealCalendarRepository.addRecipeItem(recipeID: first, on: now, mealSlot: .dinner,
          notes: nil, in: db, now: now, uuid: { UUID() })
      case .calendarNote:
        item = try MealCalendarRepository.addNoteItem(title: "First", notes: nil, on: now, mealSlot: .dinner,
          in: db, now: now, uuid: { UUID() })
        try NoteIngredientRepository.save("1 onion", for: .mealPlan(item), in: db, uuid: { UUID() })
      case .grocery:
        let row = GroceryItem(id: UUID(), groceryListID: list, title: "First", quantityText: "1",
          unit: "cup", aisle: "Produce", sortOrder: 0, dateCreated: now, dateModified: now)
        try GroceryItem.insert { row }.execute(db)
        item = row.id
      default: preconditionFailure()
      }
      return (first, second, item)
    }
    let undone = try SyncWriteGuard.editsUndone(in: database) { db -> Opened in
      switch form {
      case .menuDish, .menuNote: return .menu(try #require(try MenuItem.find(item).fetchOne(db)))
      case .calendarDish, .calendarNote: return .calendar(try #require(try MealPlanItem.find(item).fetchOne(db)))
      case .grocery: return .grocery(try #require(try GroceryItem.find(item).fetchOne(db)))
      default: preconditionFailure()
      }
    } elsewhere: { db in
      switch form {
      case .menuDish:
        try MenuRepository.saveItem(
          opened: try #require(try MenuItem.find(item).fetchOne(db)),
          kind: .recipe,
          recipeID: second,
          title: "",
          dayOffset: 1,
          mealSlot: .lunch,
          notes: nil,
          ingredients: "",
          openedIngredients: "",
          in: db,
          now: later,
          uuid: UUID.init
        )
      case .menuNote:
        try MenuRepository.saveItem(
          opened: try #require(try MenuItem.find(item).fetchOne(db)),
          kind: .note,
          recipeID: nil,
          title: "Second",
          dayOffset: 1,
          mealSlot: .lunch,
          notes: nil,
          ingredients: "1 onion\n2 carrots",
          openedIngredients: "1 onion",
          in: db,
          now: later,
          uuid: UUID.init
        )
      case .calendarDish:
        try MealCalendarRepository.saveItem(
          opened: try #require(try MealPlanItem.find(item).fetchOne(db)),
          kind: .recipe,
          recipeID: second,
          title: "",
          on: tomorrow,
          mealSlot: .lunch,
          notes: nil,
          ingredients: "",
          openedIngredients: "",
          in: db,
          now: later,
          uuid: UUID.init
        )
      case .calendarNote:
        try MealCalendarRepository.saveItem(
          opened: try #require(try MealPlanItem.find(item).fetchOne(db)),
          kind: .note,
          recipeID: nil,
          title: "Second",
          on: tomorrow,
          mealSlot: .lunch,
          notes: nil,
          ingredients: "1 onion\n2 carrots",
          openedIngredients: "1 onion",
          in: db,
          now: later,
          uuid: UUID.init
        )
      case .grocery:
        try GroceryRepository.updateItem(
          opened: try #require(try GroceryItem.find(item).fetchOne(db)),
          title: "Second",
          quantityText: "2",
          unit: "tablespoons",
          aisle: "Frozen",
          notes: nil,
          in: db,
          now: later,
          uuid: { UUID() }
        )
      default: preconditionFailure()
      }
    } save: { db, opened in
      switch opened {
      case let .menu(row):
        let note = form == .menuNote
        try MenuRepository.saveItem(opened: row, kind: note ? .note : .recipe, recipeID: note ? nil : first,
          title: note ? "First" : "", dayOffset: 0, mealSlot: .dinner, notes: "My notes",
          ingredients: note ? "1 onion\n3 peas" : "", openedIngredients: note ? "1 onion" : "",
          in: db, now: later, uuid: { UUID() })
      case let .calendar(row):
        let note = form == .calendarNote
        try MealCalendarRepository.saveItem(opened: row, kind: note ? .note : .recipe, recipeID: note ? nil : first,
          title: note ? "First" : "", on: now, mealSlot: .dinner, notes: "My notes",
          ingredients: note ? "1 onion\n3 peas" : "", openedIngredients: note ? "1 onion" : "",
          in: db, now: later, uuid: { UUID() })
      case let .grocery(row):
        try GroceryRepository.updateItem(opened: row, title: "First", quantityText: "1", unit: "cup",
          aisle: "Produce", notes: "My notes", in: db, now: later, uuid: { UUID() })
      }
    }
    #expect(undone.isEmpty)
    if form == .menuNote || form == .calendarNote {
      let parent: NoteIngredientParent = form == .menuNote ? .menu(item) : .mealPlan(item)
      let lines = try database.read { db in try NoteIngredientRepository.lines(for: parent, in: db) }
      #expect(Set(lines.map(\.originalText)) == ["1 onion", "2 carrots", "3 peas"])
    }
  }

  @Test func recipeEditorKeepsOtherDeviceChanges() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let id = try database.write { db in
      try RecipeRepository.save(draft: RecipeEditorDraft(title: "First"), in: db, now: now, uuid: { UUID() })
    }
    let undone = try SyncWriteGuard.editsUndone(in: database) { db in
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      return RecipeEditorDraft(detail: detail)
    } elsewhere: { db in
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      var draft = RecipeEditorDraft(detail: detail)
      draft.title = "Second"
      try RecipeRepository.save(draft: draft, in: db, now: now.addingTimeInterval(60), uuid: { UUID() })
    } save: { db, opened in
      var draft = opened
      draft.noteText = "My notes"
      try RecipeRepository.save(draft: draft, opened: opened, in: db, now: now.addingTimeInterval(60), uuid: { UUID() })
    }
    #expect(undone.isEmpty)
  }

  @Test func defaultsDoNotSendEdits() async throws {
    let devices = try [SyncTestDevice(), SyncTestDevice()]
    for device in devices { await YesChefDataPasses.runIfNeeded(in: device.database) }
    var index = 0
    let result = try await SyncWriteGuard.defaultsSentAsEdits {
      defer { index += 1 }
      return devices[index].engine
    }
    #expect(result.sharedRows > 0)
    #expect(result.fields.isEmpty)

    let unseeded = try [SyncTestDevice(), SyncTestDevice()]
    for device in unseeded {
      await YesChefDataPasses.runIfNeeded(in: device.database)
      try await device.database.write { db in
        try db.execute(sql: """
          UPDATE sqlitedata_icloud_metadata SET _lastKnownServerRecordAllFields = NULL
          WHERE recordType IN ('facets', 'categories', 'aiSettings')
          """)
      }
    }
    index = 0
    let broken = try await SyncWriteGuard.defaultsSentAsEdits {
      defer { index += 1 }
      return unseeded[index].engine
    }
    #expect(broken.sharedRows > 0)
    #expect(Set(broken.fields.map(\.table)) == ["facets", "categories", "aiSettings"])
  }
}

extension SyncGuardTests {
  func openingAndSavingOtherEditors(_ form: Form) throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    let id = try database.write { db -> UUID in
      switch form {
      case .menu:
        return try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 3, in: db, now: now, uuid: UUID.init)
      case .groceryList:
        return try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: UUID.init)
      case .pantry:
        return try PantryRepository.addItem(title: "Sugar", notes: nil, policy: .unlimited, in: db, now: now, uuid: UUID.init)
      case .menuPrep:
        let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 3, in: db, now: now, uuid: UUID.init)
        let id = UUID()
        try PrepPlanStepRecord.insert {
          PrepPlanStepRecord(id: id, menuID: menu, sortOrder: 0, session: "Morning", task: "Chop")
        }.execute(db)
        return id
      case .calendarPrep:
        let id = UUID()
        try CalendarPrepStepRecord.insert {
          CalendarPrepStepRecord(id: id, workDate: now, sortOrder: 0, session: "Morning", task: "Chop")
        }.execute(db)
        return id
      case .serveWith:
        let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
        let id = UUID()
        try RecipeServeWith.insert {
          RecipeServeWith(id: id, recipeID: recipe, title: "Bread", sortOrder: 0, provenance: .model,
            dateCreated: now, dateModified: now)
        }.execute(db)
        return id
      case .category:
        return try CategoryRepository.createCategory(name: "Soup", parentCategoryID: nil, in: db, now: now, uuid: UUID.init).id
      case .workbench:
        let bench = try WorkbenchRepository.addWorkbench(title: "Bench", in: db, now: now, uuid: UUID.init)
        return try WorkbenchRepository.addLogEntry(.init(body: "First"), to: bench, in: db, now: now, uuid: UUID.init)
      case .variation:
        return try addVariation(in: db, now: now)
      default: preconditionFailure()
      }
    }

    func check<Row>(
      open: (Database) throws -> Row, elsewhere: (Database) throws -> Void, save: (Database, Row) throws -> Void
    ) throws {
      let undone = try SyncWriteGuard.editsUndone(in: database, open: open, elsewhere: elsewhere, save: save)
      #expect(undone.isEmpty)
    }

    switch form {
    case .menu:
      try check { db in try #require(try Menu.find(id).fetchOne(db)) } elsewhere: { db in
        try MenuRepository.updateMenu(menuID: id, title: "Other", notes: nil, in: db, now: later)
        try MenuRepository.updateMenuDayCount(menuID: id, dayCount: 4, in: db, now: later)
      } save: { db, row in
        try MenuRepository.updateMenu(opened: row, title: row.title, notes: "Mine", dayCount: row.dayCount, in: db, now: later)
      }
    case .groceryList:
      try check { db in try #require(try GroceryList.find(id).fetchOne(db)) } elsewhere: { db in
        try GroceryRepository.updateList(listID: id, title: "Other", remindersListName: nil, in: db, now: later)
      } save: { db, row in
        try GroceryRepository.updateList(opened: row, title: row.title, remindersListName: "Mine", in: db, now: later)
      }
    case .pantry:
      try check { db in try #require(try PantryItem.find(id).fetchOne(db)) } elsewhere: { db in
        try PantryRepository.updateItem(itemID: id, title: "Brown sugar", policy: .alwaysConfirm, in: db, now: later)
      } save: { db, row in
        try PantryRepository.updateItem(opened: row, title: row.title, notes: "Mine", policy: row.policy, in: db, now: later)
      }
    case .menuPrep:
      try check { db in try #require(try PrepPlanStepRecord.find(id).fetchOne(db)) } elsewhere: { db in
        try PrepPlanStepRepository.update(id: id, session: "Morning", task: "Dice", serves: nil,
          sourceDish: nil, workDayOffset: nil, in: db, now: later)
      } save: { db, row in
        var draft = PrepPlanStep(row)
        draft.session = "Evening"
        try PrepPlanStepRepository.update(opened: row, draft: draft, in: db, now: later)
      }
    case .calendarPrep:
      try check { db in try #require(try CalendarPrepStepRecord.find(id).fetchOne(db)) } elsewhere: { db in
        try CalendarPrepRepository.update(id: id, draft: .init(workDate: now, session: "Morning", task: "Dice"), in: db)
      } save: { db, row in
        var draft = CalendarPrepStep(row)
        draft.session = "Evening"
        try CalendarPrepRepository.update(opened: row, draft: draft, in: db)
      }
    case .serveWith:
      try check { db in try #require(try RecipeServeWith.find(id).fetchOne(db)) } elsewhere: { db in
        try RecipeServeWithRepository.update(id: id, title: "Toast", note: nil, in: db, now: later)
      } save: { db, row in
        try RecipeServeWithRepository.update(opened: row, title: row.title, note: "Mine", in: db, now: later)
      }
    case .category:
      let facet = try database.write { db in try CategoryRepository.createFacet(name: "Course", in: db, now: now, uuid: UUID.init) }
      try check { db in try #require(try Category.find(id).fetchOne(db)) } elsewhere: { db in
        try CategoryRepository.updateCategory(categoryID: id, name: "Soup", facetID: facet.id, parentCategoryID: nil, in: db)
      } save: { db, row in
        try CategoryRepository.updateCategory(opened: row, name: "Stew", facetID: row.facetID, parentCategoryID: nil, in: db)
      }
    case .workbench:
      try check { db in try #require(try WorkbenchLogEntry.find(id).fetchOne(db)) } elsewhere: { db in
        try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(body: "Second"), in: db, now: later)
      } save: { db, row in
        try WorkbenchRepository.updateLogEntry(opened: row, draft: .init(body: row.body, outcome: "Mine"), in: db, now: later)
      }
    case .variation:
      try check { db in try openVariation(id, in: db) } elsewhere: { db in
        try RecipeRepository.renameVariation(id, to: "Other", in: db, now: later)
        let recipe = try #require(try RecipeVariation.find(id).fetchOne(db)).recipeID
        try IngredientLine.where { $0.recipeID.eq(recipe) && $0.originalText.eq("1 egg") }
          .update { $0.originalText = "2 eggs" }.execute(db)
      } save: { db, opened in
        try RecipeRepository.saveEditedVariation(
          opened: opened, resolvedDetail: try opened.recipeDetail.resolved(applying: opened.variation).detail,
          name: opened.variation.name, note: "Mine", in: db, now: later
        )
      }
    default: preconditionFailure()
    }
  }

  private func addVariation(in db: Database, now: Date) throws -> UUID {
    let recipe = try RecipeRepository.save(
      draft: RecipeEditorDraft(title: "Pancakes", ingredientText: "1 egg\n1 cup milk"), in: db, now: now, uuid: UUID.init
    )
    let egg = try #require(try IngredientLine.where { $0.recipeID.eq(recipe) }.order(by: \.sortOrder).fetchOne(db))
    return try RecipeRepository.keepAdjustmentProposalAsVariation(
      RecipeAdjustmentProposal(ingredientOps: [
        .scale(RecipeIngredientReference(id: egg.id), line: "4 eggs"), .add(line: "Salt", sectionName: nil),
      ]),
      recipeID: recipe, name: "Double", deliberationBody: nil, in: db, now: now, uuid: UUID.init
    ).id
  }

  private func openVariation(_ id: UUID, in db: Database) throws -> OpenedRecipeVariation {
    let variation = try #require(try RecipeVariation.find(id).fetchOne(db))
    return OpenedRecipeVariation(
      variation: variation, recipeDetail: try #require(try RecipeRepository.fetchDetail(recipeID: variation.recipeID, in: db))
    )
  }
}

extension SyncGuardTests {
  @Test(arguments: Form.allCases)
  func savingUnchangedFormWritesNothing(_ form: Form) throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    try database.write { db in
      func check<Row: Equatable>(
        _ opened: Row, fetch: () throws -> Row?, save: (Row) throws -> Void
      ) throws {
        let writesBefore = db.totalChangesCount
        try save(opened)
        #expect(db.totalChangesCount == writesBefore)
        #expect(try fetch() == opened)
      }
      switch form {
      case .menuDish, .menuNote:
        let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 2, in: db, now: now, uuid: UUID.init)
        let id: UUID
        if form == .menuDish {
          let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
          id = try MenuRepository.addRecipeItem(menuID: menu, recipeID: recipe, dayOffset: 0, mealSlot: .dinner,
            notes: nil, in: db, now: now, uuid: UUID.init)
        } else {
          id = try MenuRepository.addNoteItem(menuID: menu, title: "Soup", notes: nil, dayOffset: 0,
            mealSlot: .dinner, in: db, now: now, uuid: UUID.init)
          try NoteIngredientRepository.save("1 onion", for: .menu(id), in: db, uuid: UUID.init)
        }
        let lines = form == .menuNote ? "1 onion" : ""
        try check(try #require(try MenuItem.find(id).fetchOne(db))) { try MenuItem.find(id).fetchOne(db) } save: { row in
          try MenuRepository.saveItem(opened: row, kind: row.kind, recipeID: row.recipeID, title: row.title,
            dayOffset: row.dayOffset, mealSlot: row.mealSlot, notes: row.notes, ingredients: lines, openedIngredients: lines,
            in: db, now: later, uuid: UUID.init)
        }
      case .calendarDish, .calendarNote:
        let id: UUID
        if form == .calendarDish {
          let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
          id = try MealCalendarRepository.addRecipeItem(recipeID: recipe, on: now, mealSlot: .dinner,
            notes: nil, in: db, now: now, uuid: UUID.init)
        } else {
          id = try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: now, mealSlot: .dinner,
            in: db, now: now, uuid: UUID.init)
          try NoteIngredientRepository.save("1 onion", for: .mealPlan(id), in: db, uuid: UUID.init)
        }
        let lines = form == .calendarNote ? "1 onion" : ""
        try check(try #require(try MealPlanItem.find(id).fetchOne(db))) { try MealPlanItem.find(id).fetchOne(db) } save: { row in
          try MealCalendarRepository.saveItem(opened: row, kind: row.kind, recipeID: row.recipeID, title: row.title,
            on: row.scheduledDate, mealSlot: row.mealSlot, notes: row.notes, ingredients: lines, openedIngredients: lines,
            in: db, now: later, uuid: UUID.init)
        }
      case .grocery:
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: UUID.init)
        let id = try GroceryRepository.addCustomItem(title: "Onion", groceryListID: list, in: db, now: now, uuid: UUID.init)
        try check(try #require(try GroceryItem.find(id).fetchOne(db))) { try GroceryItem.find(id).fetchOne(db) } save: { row in
          try GroceryRepository.updateItem(opened: row, title: row.title, quantityText: row.quantityText,
            unit: row.unit, aisle: row.aisle, notes: row.notes, in: db, now: later, uuid: UUID.init)
        }
      case .menu:
        let id = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 2, in: db, now: now, uuid: UUID.init)
        try check(try #require(try Menu.find(id).fetchOne(db))) { try Menu.find(id).fetchOne(db) } save: { row in
          try MenuRepository.updateMenu(opened: row, title: row.title, notes: row.notes, dayCount: row.dayCount, in: db, now: later)
        }
      case .groceryList:
        let id = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: UUID.init)
        try check(try #require(try GroceryList.find(id).fetchOne(db))) { try GroceryList.find(id).fetchOne(db) } save: { row in
          try GroceryRepository.updateList(opened: row, title: row.title, remindersListName: row.remindersListName, in: db, now: later)
        }
      case .pantry:
        let id = try PantryRepository.addItem(title: "Sugar", notes: nil, policy: .unlimited, in: db, now: now, uuid: UUID.init)
        try check(try #require(try PantryItem.find(id).fetchOne(db))) { try PantryItem.find(id).fetchOne(db) } save: { row in
          try PantryRepository.updateItem(opened: row, title: row.title, notes: row.notes, policy: row.policy, in: db, now: later)
        }
      case .menuPrep:
        let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 2, in: db, now: now, uuid: UUID.init)
        let id = UUID()
        try PrepPlanStepRecord.insert {
          PrepPlanStepRecord(id: id, menuID: menu, sortOrder: 0, session: "Morning", task: "Chop")
        }.execute(db)
        try check(try #require(try PrepPlanStepRecord.find(id).fetchOne(db))) { try PrepPlanStepRecord.find(id).fetchOne(db) } save: { row in
          try PrepPlanStepRepository.update(opened: row, draft: .init(row), in: db, now: later)
        }
      case .calendarPrep:
        let id = UUID()
        try CalendarPrepStepRecord.insert {
          CalendarPrepStepRecord(id: id, workDate: now, sortOrder: 0, session: "Morning", task: "Chop")
        }.execute(db)
        try check(try #require(try CalendarPrepStepRecord.find(id).fetchOne(db))) { try CalendarPrepStepRecord.find(id).fetchOne(db) } save: { row in
          try CalendarPrepRepository.update(opened: row, draft: .init(row), in: db)
        }
      case .serveWith:
        let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
        let id = UUID()
        try RecipeServeWith.insert {
          RecipeServeWith(id: id, recipeID: recipe, title: "Bread", sortOrder: 0, provenance: .model, dateCreated: now, dateModified: now)
        }.execute(db)
        try check(try #require(try RecipeServeWith.find(id).fetchOne(db))) { try RecipeServeWith.find(id).fetchOne(db) } save: { row in
          try RecipeServeWithRepository.update(opened: row, title: row.title, note: row.note, in: db, now: later)
        }
      case .category:
        let row = try CategoryRepository.createCategory(name: "Soup", parentCategoryID: nil, in: db, now: now, uuid: UUID.init)
        try check(row) { try Category.find(row.id).fetchOne(db) } save: { row in
          try CategoryRepository.updateCategory(opened: row, name: row.name, facetID: row.facetID, parentCategoryID: row.parentCategoryID, in: db)
        }
      case .workbench:
        let bench = try WorkbenchRepository.addWorkbench(title: "Bench", in: db, now: now, uuid: UUID.init)
        let id = try WorkbenchRepository.addLogEntry(.init(body: "First"), to: bench, in: db, now: now, uuid: UUID.init)
        try check(try #require(try WorkbenchLogEntry.find(id).fetchOne(db))) { try WorkbenchLogEntry.find(id).fetchOne(db) } save: { row in
          try WorkbenchRepository.updateLogEntry(opened: row, draft: .init(kind: row.kind, body: row.body,
            hypothesis: row.hypothesis, change: row.change, rationale: row.rationale, outcome: row.outcome,
            relatedRecipeID: row.relatedRecipeID), in: db, now: later)
        }
      case .variation:
        let opened = try openVariation(try addVariation(in: db, now: now), in: db)
        try check(opened.variation) { try RecipeVariation.find(opened.variation.id).fetchOne(db) } save: { row in
          try RecipeRepository.saveEditedVariation(
            opened: opened, resolvedDetail: try opened.recipeDetail.resolved(applying: row).detail,
            name: row.name, note: row.note ?? "", in: db, now: later
          )
        }
      }
    }
  }
}
