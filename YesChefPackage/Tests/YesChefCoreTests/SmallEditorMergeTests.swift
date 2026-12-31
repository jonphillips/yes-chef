import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

struct SmallEditorMergeTests {
  @Test func openingAndSavingKeepsOtherDeviceChanges() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    try database.write { db in
      let menuID = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 3, in: db, now: now, uuid: UUID.init)
      let menu = try #require(try Menu.find(menuID).fetchOne(db))
      try MenuRepository.updateMenu(menuID: menuID, title: "Other menu", notes: nil, in: db, now: later)
      try MenuRepository.updateMenuDayCount(menuID: menuID, dayCount: 4, in: db, now: later)
      try MenuRepository.updateMenu(opened: menu, title: menu.title, notes: "My notes", dayCount: 3, in: db, now: later)
      let savedMenu = try #require(try Menu.find(menuID).fetchOne(db))
      #expect(savedMenu.title == "Other menu" && savedMenu.dayCount == 4 && savedMenu.notes == "My notes")

      let listID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: UUID.init)
      let list = try #require(try GroceryList.find(listID).fetchOne(db))
      try GroceryRepository.updateList(listID: listID, title: "Other list", remindersListName: nil, in: db, now: later)
      try GroceryRepository.updateList(opened: list, title: list.title, remindersListName: "Reminders", in: db, now: later)
      let savedList = try #require(try GroceryList.find(listID).fetchOne(db))
      #expect(savedList.title == "Other list" && savedList.remindersListName == "Reminders")

      let pantryID = try PantryRepository.addItem(title: "Sugar", notes: nil, policy: .unlimited, in: db, now: now, uuid: UUID.init)
      let pantry = try #require(try PantryItem.find(pantryID).fetchOne(db))
      try PantryRepository.updateItem(itemID: pantryID, title: "Brown sugar", policy: .alwaysConfirm, in: db, now: later)
      try PantryRepository.updateItem(opened: pantry, title: pantry.title, notes: "My notes", policy: .unlimited, in: db, now: later)
      let savedPantry = try #require(try PantryItem.find(pantryID).fetchOne(db))
      #expect(savedPantry.title == "Brown sugar" && savedPantry.policy == .alwaysConfirm && savedPantry.notes == "My notes")

      let stepID = UUID()
      try PrepPlanStepRecord.insert {
        PrepPlanStepRecord(id: stepID, menuID: menuID, sortOrder: 0, session: "Morning", task: "Chop")
      }.execute(db)
      let step = try #require(try PrepPlanStepRecord.find(stepID).fetchOne(db))
      try PrepPlanStepRepository.update(id: stepID, session: "Morning", task: "Dice", serves: nil,
        sourceDish: nil, workDayOffset: nil, in: db, now: later)
      var stepDraft = PrepPlanStep(step)
      stepDraft.session = "Evening"
      try PrepPlanStepRepository.update(opened: step, draft: stepDraft, in: db, now: later)
      let savedStep = try #require(try PrepPlanStepRecord.find(stepID).fetchOne(db))
      #expect(savedStep.task == "Dice" && savedStep.session == "Evening")

      let calendarID = UUID()
      try CalendarPrepStepRecord.insert {
        CalendarPrepStepRecord(id: calendarID, workDate: now, sortOrder: 0, session: "Morning", task: "Chop")
      }.execute(db)
      let calendar = try #require(try CalendarPrepStepRecord.find(calendarID).fetchOne(db))
      try CalendarPrepRepository.update(id: calendarID, draft: .init(workDate: now, session: "Morning", task: "Dice"), in: db)
      var calendarDraft = CalendarPrepStep(calendar)
      calendarDraft.session = "Evening"
      try CalendarPrepRepository.update(opened: calendar, draft: calendarDraft, in: db)
      let savedCalendar = try #require(try CalendarPrepStepRecord.find(calendarID).fetchOne(db))
      #expect(savedCalendar.task == "Dice" && savedCalendar.session == "Evening")

      let recipeID = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
      let serveID = UUID()
      try RecipeServeWith.insert {
        RecipeServeWith(id: serveID, recipeID: recipeID, title: "Bread", note: nil, sortOrder: 0,
          provenance: .model, dateCreated: now, dateModified: now)
      }.execute(db)
      let serve = try #require(try RecipeServeWith.find(serveID).fetchOne(db))
      try RecipeServeWithRepository.update(id: serveID, title: "Toast", note: nil, in: db, now: later)
      try RecipeServeWithRepository.update(opened: serve, title: serve.title, note: "Warm", in: db, now: later)
      let savedServe = try #require(try RecipeServeWith.find(serveID).fetchOne(db))
      #expect(savedServe.title == "Toast" && savedServe.note == "Warm")

      let facet = try CategoryRepository.createFacet(name: "Course", in: db, now: now, uuid: UUID.init)
      let category = try CategoryRepository.createCategory(name: "Soup", parentCategoryID: nil, in: db, now: now, uuid: UUID.init)
      try CategoryRepository.updateCategory(categoryID: category.id, name: category.name, facetID: facet.id,
        parentCategoryID: nil, in: db)
      try CategoryRepository.updateCategory(opened: category, name: "Stew", facetID: nil, parentCategoryID: nil, in: db)
      let savedCategory = try #require(try Category.find(category.id).fetchOne(db))
      #expect(savedCategory.name == "Stew" && savedCategory.facetID == facet.id)

      let workbench = try WorkbenchRepository.addWorkbench(title: "Bench", in: db, now: now, uuid: UUID.init)
      let entryID = try WorkbenchRepository.addLogEntry(.init(body: "First"), to: workbench, in: db, now: now, uuid: UUID.init)
      let entry = try #require(try WorkbenchLogEntry.find(entryID).fetchOne(db))
      try WorkbenchRepository.updateLogEntry(entryID: entryID, draft: .init(body: "Second"), in: db, now: later)
      try WorkbenchRepository.updateLogEntry(opened: entry, draft: .init(body: entry.body, outcome: "Worked"), in: db, now: later)
      let savedEntry = try #require(try WorkbenchLogEntry.find(entryID).fetchOne(db))
      #expect(savedEntry.body == "Second" && savedEntry.outcome == "Worked")
    }
  }

  @Test func unchangedFormsDoNotWriteAndAmountMovesTogether() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    try database.write { db in
      let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: UUID.init)
      let id = try GroceryRepository.addCustomItem(title: "Onion", quantityText: "1", unit: "cup",
        aisle: "Produce", groceryListID: list, in: db, now: now, uuid: UUID.init)
      let opened = try #require(try GroceryItem.find(id).fetchOne(db))
      try GroceryItem.find(id).update {
        $0.quantityText = #bind("2")
        $0.quantity = #bind(2)
        $0.dateModified = later
      }.execute(db)
      let current = try #require(try GroceryItem.find(id).fetchOne(db))
      try GroceryRepository.updateItem(opened: opened, title: " Onion ", quantityText: "1", unit: "cup",
        aisle: "Produce", notes: "  ", in: db, now: later.addingTimeInterval(60), uuid: UUID.init)
      #expect(try GroceryItem.find(id).fetchOne(db) == current)
      try GroceryRepository.updateItem(opened: opened, title: "Onion", quantityText: "1", unit: "tablespoons",
        aisle: "Produce", notes: nil, in: db, now: later, uuid: UUID.init)
      let saved = try #require(try GroceryItem.find(id).fetchOne(db))
      #expect(saved.quantityText == "1" && saved.unit == "tablespoons" && saved.quantity == nil)
    }
  }

  @Test func noteLinesAndKindMergeWithTheLatestDish() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let later = now.addingTimeInterval(60)
    try database.write { db in
      let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
      let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 3, in: db, now: now, uuid: UUID.init)
      let id = try MenuRepository.addNoteItem(menuID: menu, title: "Soup", notes: nil, dayOffset: 0,
        mealSlot: .dinner, in: db, now: now, uuid: UUID.init)
      try NoteIngredientRepository.save("1 onion", for: .menu(id), in: db, uuid: UUID.init)
      let opened = try #require(try MenuItem.find(id).fetchOne(db))
      try MenuItem.find(id).update { $0.title = #bind("Broth") }.execute(db)
      try NoteIngredientRepository.save("1 onion\n2 carrots", for: .menu(id), in: db, uuid: UUID.init)
      try MenuRepository.saveItem(opened: opened, kind: .note, recipeID: nil, title: "Soup", dayOffset: 0,
        mealSlot: .dinner, notes: nil, ingredients: "1 onion\n3 peas", openedIngredients: "1 onion",
        in: db, now: later, uuid: UUID.init)
      let lines = try NoteIngredientRepository.lines(for: .menu(id), in: db).map(\.originalText)
      #expect(Set(lines) == ["1 onion", "2 carrots", "3 peas"])
      #expect(try MenuItem.find(id).fetchOne(db)?.title == "Broth")

      let note = try #require(try MenuItem.find(id).fetchOne(db))
      let text = lines.joined(separator: "\n")
      try MenuRepository.saveItem(opened: note, kind: .recipe, recipeID: recipe, title: "", dayOffset: 1,
        mealSlot: .lunch, notes: nil, ingredients: "", openedIngredients: text, in: db, now: later, uuid: UUID.init)
      let dish = try #require(try MenuItem.find(id).fetchOne(db))
      #expect(try NoteIngredientRepository.lines(for: .menu(id), in: db).isEmpty)
      try MenuRepository.saveItem(opened: note, kind: .note, recipeID: nil, title: "Broth", dayOffset: 0,
        mealSlot: .dinner, notes: "My notes", ingredients: text, openedIngredients: text, in: db, now: later, uuid: UUID.init)
      let kept = try #require(try MenuItem.find(id).fetchOne(db))
      #expect(kept.kind == .recipe && kept.dayOffset == dish.dayOffset && kept.sortOrder == dish.sortOrder && kept.notes == "My notes")

      try MenuRepository.saveItem(opened: note, kind: .note, recipeID: nil, title: "Broth", dayOffset: 0,
        mealSlot: .dinner, notes: "My notes", ingredients: text + "\n4 beans", openedIngredients: text,
        in: db, now: later, uuid: UUID.init)
      let restored = try #require(try MenuItem.find(id).fetchOne(db))
      #expect(restored.kind == .note && restored.recipeID == nil && restored.dayOffset == dish.dayOffset)
      #expect(try NoteIngredientRepository.lines(for: .menu(id), in: db).map(\.originalText) == lines + ["4 beans"])

      try MenuRepository.saveItem(opened: restored, kind: .recipe, recipeID: recipe, title: "", dayOffset: 1,
        mealSlot: .lunch, notes: nil, ingredients: "", openedIngredients: "", in: db, now: later, uuid: UUID.init)
      let openedDish = try #require(try MenuItem.find(id).fetchOne(db))
      try Recipe.find(recipe).update { $0.archived = true }.execute(db)
      try MenuRepository.saveItem(opened: openedDish, kind: .recipe, recipeID: recipe, title: "", dayOffset: 1,
        mealSlot: .lunch, notes: "Archived is fine", ingredients: "", openedIngredients: "", in: db, now: later, uuid: UUID.init)
      #expect(try MenuItem.find(id).fetchOne(db)?.notes == "Archived is fine")
    }
  }


  @Test func staleDishSavePreservesNewNoteIngredients() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    try database.write { db in
      let recipe = try RecipeRepository.save(draft: RecipeEditorDraft(title: "Soup"), in: db, now: now, uuid: UUID.init)
      let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 2, in: db, now: now, uuid: UUID.init)
      let id = try MenuRepository.addRecipeItem(menuID: menu, recipeID: recipe, dayOffset: 0, mealSlot: .dinner,
        notes: nil, in: db, now: now, uuid: UUID.init)
      let dish = try #require(try MenuItem.find(id).fetchOne(db))
      try MenuRepository.saveItem(opened: dish, kind: .note, recipeID: nil, title: "Stew", dayOffset: 1,
        mealSlot: .lunch, notes: nil, ingredients: "1 onion\n2 carrots", openedIngredients: "",
        in: db, now: now, uuid: UUID.init)
      let lines = try NoteIngredientRepository.lines(for: .menu(id), in: db)
      #expect(lines.map(\.originalText) == ["1 onion", "2 carrots"])
      try MenuRepository.saveItem(opened: dish, kind: .recipe, recipeID: recipe, title: "", dayOffset: 0,
        mealSlot: .dinner, notes: "Serve warm", ingredients: "", openedIngredients: "", in: db, now: now, uuid: UUID.init)
      let saved = try #require(try MenuItem.find(id).fetchOne(db))
      #expect(saved.kind == .note && saved.title == "Stew" && saved.dayOffset == 1 && saved.notes == "Serve warm")
      let savedLines = try NoteIngredientRepository.lines(for: .menu(id), in: db)
      #expect(savedLines.map(\.id) == lines.map(\.id))
      #expect(savedLines.map(\.originalText) == lines.map(\.originalText))
    }
  }

  @Test func calendarDateDisplayDoesNotMoveAnUntouchedDate() throws {
    let database = try syncTestDatabase()
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 820_000_000))
    let openedDate = day.addingTimeInterval(3600)
    try database.write { db in
      let id = try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: openedDate, mealSlot: .dinner,
        in: db, now: day, uuid: UUID.init)
      let opened = try #require(try MealPlanItem.find(id).fetchOne(db))
      let moved = day.addingTimeInterval(86_400)
      try MealPlanItem.find(id).update { $0.scheduledDate = #bind(moved) }.execute(db)
      try MealCalendarRepository.saveItem(opened: opened, kind: .note, recipeID: nil, title: "Soup",
        on: day, mealSlot: .dinner, notes: "Mine", ingredients: "", openedIngredients: "", in: db, now: day, uuid: UUID.init)
      let saved = try #require(try MealPlanItem.find(id).fetchOne(db))
      #expect(saved.scheduledDate == moved && saved.notes == "Mine")
    }
  }

  @Test func experimentEditsSurviveAConcurrentKindChange() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    try database.write { db in
      let bench = try WorkbenchRepository.addWorkbench(title: "Bench", in: db, now: now, uuid: UUID.init)
      let id = try WorkbenchRepository.addLogEntry(.init(kind: .experiment, body: "Legacy",
        hypothesis: "First", change: "Chill", rationale: "Texture"), to: bench, in: db, now: now, uuid: UUID.init)
      let opened = try #require(try WorkbenchLogEntry.find(id).fetchOne(db))
      try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(kind: .note, body: "Legacy"), in: db, now: now)
      try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(kind: .note, body: "Legacy", outcome: "Done"), in: db, now: now)
      try WorkbenchRepository.updateLogEntry(opened: opened, draft: .init(kind: .experiment, body: "Legacy",
        hypothesis: "Second", change: "Chill", rationale: "Texture"), in: db, now: now)
      let saved = try #require(try WorkbenchLogEntry.find(id).fetchOne(db))
      #expect(saved.kind == .experiment && saved.hypothesis == "Second" && saved.change == "Chill")
      #expect(saved.outcome == "Done")
      try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(kind: .note, body: "Legacy"), in: db, now: now)
      try WorkbenchRepository.updateLogEntry(opened: opened, draft: .init(kind: .experiment, body: "Legacy", outcome: "Done"),
        in: db, now: now)
      let cleared = try #require(try WorkbenchLogEntry.find(id).fetchOne(db))
      #expect(cleared.kind == .note && cleared.outcome == "Done")
      try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(kind: .experiment, body: "Legacy"), in: db, now: now)
      try WorkbenchRepository.updateLogEntry(opened: opened, draft: .init(kind: .experiment, body: "Legacy",
        hypothesis: "Second", change: "Chill", rationale: "Texture"), in: db, now: now)
      let restored = try #require(try WorkbenchLogEntry.find(id).fetchOne(db))
      #expect(restored.kind == .experiment && restored.hypothesis == "Second" && restored.rationale == "Texture")
      try WorkbenchRepository.updateLogEntry(entryID: id, draft: .init(kind: .experiment, body: "Legacy",
        hypothesis: "First", change: "Bake", rationale: "Texture"), in: db, now: now)
      try WorkbenchRepository.updateLogEntry(opened: opened, draft: .init(kind: .experiment, body: "Legacy",
        hypothesis: "Second", change: "Chill", rationale: "Texture"), in: db, now: now)
      let merged = try #require(try WorkbenchLogEntry.find(id).fetchOne(db))
      #expect(merged.hypothesis == "Second" && merged.change == "Bake")
    }
  }


  @Test func calendarSlotMoveUsesTheDestinationDay() throws {
    let database = try syncTestDatabase()
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 820_000_000))
    try database.write { db in
      let id = try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: day.addingTimeInterval(3600),
        mealSlot: .lunch, in: db, now: day, uuid: UUID.init)
      let dinner = try MealCalendarRepository.addNoteItem(title: "Bread", notes: nil, on: day,
        mealSlot: .dinner, in: db, now: day, uuid: UUID.init)
      let opened = try #require(try MealPlanItem.find(id).fetchOne(db))
      let existing = try #require(try MealPlanItem.find(dinner).fetchOne(db))
      try MealCalendarRepository.saveItem(opened: opened, kind: .note, recipeID: nil, title: "Soup",
        on: day, mealSlot: .dinner, notes: nil, ingredients: "", openedIngredients: "", in: db, now: day, uuid: UUID.init)
      let saved = try #require(try MealPlanItem.find(id).fetchOne(db))
      #expect(saved.scheduledDate == day && saved.mealSlot == .dinner && saved.sortOrder > existing.sortOrder)
    }
  }


  @Test func slotMovePreservesAConcurrentDate() throws {
    let database = try syncTestDatabase()
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 820_000_000))
    try database.write { db in
      let id = try MealCalendarRepository.addNoteItem(title: "Soup", notes: nil, on: day,
        mealSlot: .lunch, in: db, now: day, uuid: UUID.init)
      let opened = try #require(try MealPlanItem.find(id).fetchOne(db))
      let nextDay = day.addingTimeInterval(86_400)
      let dinner = try MealCalendarRepository.addNoteItem(title: "Bread", notes: nil, on: nextDay,
        mealSlot: .dinner, in: db, now: day, uuid: UUID.init)
      let dinnerRow = try #require(try MealPlanItem.find(dinner).fetchOne(db))
      let moved = nextDay.addingTimeInterval(3 * 3600)
      try MealPlanItem.find(id).update { $0.scheduledDate = #bind(moved) }.execute(db)
      try MealCalendarRepository.saveItem(opened: opened, kind: .note, recipeID: nil, title: "Soup",
        on: day, mealSlot: .dinner, notes: nil, ingredients: "", openedIngredients: "", in: db, now: day, uuid: UUID.init)
      let saved = try #require(try MealPlanItem.find(id).fetchOne(db))
      #expect(saved.scheduledDate == moved && saved.sortOrder > dinnerRow.sortOrder)
    }
  }

  @Test func reservationShownAsANoteIsNotAnEdit() throws {
    let database = try syncTestDatabase()
    let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    try database.write { db in
      let menu = try MenuRepository.addMenu(title: "Menu", notes: nil, dayCount: 2, in: db, now: now, uuid: UUID.init)
      let id = try MenuRepository.addNoteItem(menuID: menu, title: "Bistro", notes: nil, dayOffset: 0,
        mealSlot: .dinner, in: db, now: now, uuid: UUID.init)
      try MenuItem.find(id).update { $0.kind = #bind(.reservation) }.execute(db)
      let opened = try #require(try MenuItem.find(id).fetchOne(db))
      try MenuItem.find(id).update { $0.title = #bind("Trattoria") }.execute(db)
      let current = try #require(try MenuItem.find(id).fetchOne(db))
      func save(ingredients: String) throws -> MenuItem {
        try MenuRepository.saveItem(opened: opened, kind: .note, recipeID: nil, title: "Bistro", dayOffset: 0,
          mealSlot: .dinner, notes: nil, ingredients: ingredients, openedIngredients: "",
          in: db, now: now.addingTimeInterval(60), uuid: UUID.init)
        return try #require(try MenuItem.find(id).fetchOne(db))
      }
      #expect(try save(ingredients: "") == current)
      let note = try save(ingredients: "1 lemon")
      #expect(note.kind == .note && note.title == "Trattoria")
      #expect(try NoteIngredientRepository.lines(for: .menu(id), in: db).map(\.originalText) == ["1 lemon"])
    }
  }
}
