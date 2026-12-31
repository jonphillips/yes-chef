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
  }

  enum Opened {
    case menu(MenuItem)
    case calendar(MealPlanItem)
    case grocery(GroceryItem)
  }

  @Test(arguments: Form.allCases)
  func openingAndSavingKeepsOtherDeviceChanges(_ form: Form) throws {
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
      }
      return (first, second, item)
    }
    let undone = try SyncWriteGuard.editsUndone(in: database) { db -> Opened in
      switch form {
      case .menuDish, .menuNote: return .menu(try #require(try MenuItem.find(item).fetchOne(db)))
      case .calendarDish, .calendarNote: return .calendar(try #require(try MealPlanItem.find(item).fetchOne(db)))
      case .grocery: return .grocery(try #require(try GroceryItem.find(item).fetchOne(db)))
      }
    } elsewhere: { db in
      switch form {
      case .menuDish:
        try MenuRepository.updateRecipeItem(itemID: item, recipeID: second, dayOffset: 1, mealSlot: .lunch,
          notes: nil, in: db, now: later)
      case .menuNote:
        try MenuRepository.updateNoteItem(itemID: item, title: "Second", notes: nil, dayOffset: 1,
          mealSlot: .lunch, in: db, now: later)
        try NoteIngredientRepository.save("1 onion\n2 carrots", for: .menu(item), in: db, uuid: { UUID() })
      case .calendarDish:
        try MealCalendarRepository.updateRecipeItem(itemID: item, recipeID: second, on: tomorrow, mealSlot: .lunch,
          notes: nil, in: db, now: later)
      case .calendarNote:
        try MealCalendarRepository.updateNoteItem(itemID: item, title: "Second", notes: nil, on: tomorrow,
          mealSlot: .lunch, in: db, now: later)
        try NoteIngredientRepository.save("1 onion\n2 carrots", for: .mealPlan(item), in: db, uuid: { UUID() })
      case .grocery:
        try GroceryRepository.updateItem(itemID: item, title: "Second", quantityText: "2", unit: "tablespoons",
          aisle: "Frozen", notes: nil, in: db, now: later, uuid: { UUID() })
      }
    } save: { db, opened in
      switch opened {
      case let .menu(row):
        let note = form == .menuNote
        try MenuRepository.saveItem(opened: row, kind: note ? .note : .recipe, recipeID: note ? nil : first,
          title: note ? "First" : "", dayOffset: 0, mealSlot: .dinner, notes: "My notes",
          ingredients: note ? "1 onion" : "", openedIngredients: note ? "1 onion" : "",
          in: db, now: later, uuid: { UUID() })
      case let .calendar(row):
        let note = form == .calendarNote
        try MealCalendarRepository.saveItem(opened: row, kind: note ? .note : .recipe, recipeID: note ? nil : first,
          title: note ? "First" : "", on: now, mealSlot: .dinner, notes: "My notes",
          ingredients: note ? "1 onion" : "", openedIngredients: note ? "1 onion" : "",
          in: db, now: later, uuid: { UUID() })
      case let .grocery(row):
        try GroceryRepository.updateItem(opened: row, title: "First", quantityText: "1", unit: "cup",
          aisle: "Produce", notes: "My notes", in: db, now: later, uuid: { UUID() })
      }
    }
    #expect(undone.isEmpty)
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
