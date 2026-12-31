import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct SmallEditorModelTests {
  @Test func menuEditorKeepsChangesMadeAfterOpening() throws {
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
      let (menu, item) = try database.write { db in
        let menuID = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 3, in: db, now: now, uuid: { UUID() })
        let itemID = try MenuRepository.addNoteItem(menuID: menuID, title: "Soup", notes: nil, dayOffset: 0,
          mealSlot: .dinner, in: db, now: now, uuid: { UUID() })
        return (try #require(try Menu.find(menuID).fetchOne(db)), try #require(try MenuItem.find(itemID).fetchOne(db)))
      }
      let model = MenuLibraryModel()
      model.editItemButtonTapped(menu: menu, row: MenuItemRowData(item: item))
      guard case let .addItem(context)? = model.destination, let opened = context.opened else {
        Issue.record("Expected an edit context")
        return
      }
      try database.write { db in
        try MenuItem.find(item.id).update { $0.dayOffset = #bind(1) }.execute(db)
      }
      #expect(model.updateNoteItemButtonTapped(opened: opened, openedIngredients: context.ingredients,
        kind: .note, title: context.noteTitle, notes: "My notes", ingredients: context.ingredients,
        dayOffset: context.dayOffset, mealSlot: context.mealSlot))
      let saved = try #require(try database.read { db in try MenuItem.find(item.id).fetchOne(db) })
      #expect(saved.dayOffset == 1 && saved.notes == "My notes")
    }
  }

  @Test func deletingACalendarItemRemovesItsRow() async throws {
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 820_000_000))
      let id = try await database.write { db in
        try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: day, mealSlot: .dinner,
          in: db, now: day, uuid: { UUID() })
      }
      let model = MealCalendarModel(selectedDate: day)
      await model.reloadAfterExternalChange()
      #expect(model.itemRows.contains { $0.item.id == id })
      model.confirmDeleteItemButtonTapped(itemID: id)
      #expect(!model.itemRows.contains { $0.item.id == id })
      #expect(try await database.read { db in try MealPlanItem.find(id).fetchOne(db) } == nil)
    }
  }

  @Test func calendarEditorKeepsChangesMadeAfterOpening() async throws {
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 820_000_000))
      let id = try await database.write { db in
        try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: day, mealSlot: .dinner,
          in: db, now: day, uuid: { UUID() })
      }
      let model = MealCalendarModel(selectedDate: day)
      await model.reloadAfterExternalChange()
      model.editButtonTapped(itemID: id)
      guard case let .itemEditor(context)? = model.destination, let opened = context.opened else {
        Issue.record("Expected an edit context")
        return
      }
      try await database.write { db in
        try MealPlanItem.find(id).update { $0.mealSlot = #bind(MealPlanItemSlot.lunch) }.execute(db)
      }
      #expect(model.saveNoteItemButtonTapped(opened: opened, openedIngredients: context.ingredients,
        title: context.title, notes: "My notes", ingredients: context.ingredients, date: context.date, mealSlot: context.mealSlot))
      let saved = try #require(try await database.read { db in try MealPlanItem.find(id).fetchOne(db) })
      #expect(saved.mealSlot == .lunch && saved.notes == "My notes")
    }
  }

  @Test func groceryEditorKeepsChangesMadeAfterOpening() throws {
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
      let id = try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { UUID() })
        return try GroceryRepository.addCustomItem(title: "Onion", quantityText: "1", unit: "cup",
          groceryListID: list, in: db, now: now, uuid: { UUID() })
      }
      let model = GroceryLibraryModel()
      model.editItemButtonTapped(itemID: id)
      guard case let .editItem(draft)? = model.destination, let opened = draft.opened else {
        Issue.record("Expected an edit context")
        return
      }
      try database.write { db in
        try GroceryItem.find(id).update { $0.title = #bind("Red onion") }.execute(db)
      }
      #expect(model.saveItemButtonTapped(opened: opened, title: draft.title, quantityText: draft.quantityText,
        unit: draft.unit, aisle: draft.aisle, notes: "My notes"))
      let saved = try #require(try database.read { db in try GroceryItem.find(id).fetchOne(db) })
      #expect(saved.title == "Red onion" && saved.notes == "My notes")
    }
  }

  @Test func pantryThresholdReadsAsItWasTyped() {
    #expect(PantryPolicy.threshold(quantity: 2, unit: "cups").pantrySummary == "Remind above 2 cups")
    #expect(PantryPolicy.threshold(quantity: 0.1234567, unit: "cups").pantrySummary == "Remind above 0.1234567 cups")
  }
}
