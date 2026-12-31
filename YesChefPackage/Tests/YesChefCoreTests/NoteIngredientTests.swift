import Dependencies
import Foundation
import GRDB
import Testing
import YesChefCore

struct NoteIngredientMigrationTests {
  @Test func migrationPreservesExistingRows() throws {
    let database = try DatabaseQueue()
    let migrator = YesChefSchema.migrator()
    try migrator.migrate(database, upTo: "Add Serve With edit timestamp")
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let calendarID = UUID(), menuID = UUID(), menuItemID = UUID(), sourceID = UUID(), groceryID = UUID()
    try database.write { db in
      try MealPlanItem.insert {
        MealPlanItem(id: calendarID, kind: .note, title: "Broccolini", scheduledDate: now,
          mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now)
      }.execute(db)
      try Menu.insert { Menu(id: menuID, title: "Dinner", dayCount: 1, dateCreated: now, dateModified: now) }.execute(db)
      try MenuItem.insert {
        MenuItem(id: menuItemID, menuID: menuID, kind: .note, title: "Salad", dayOffset: 0,
          mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now)
      }.execute(db)
      let listID = try GroceryRepository.addList(title: "Shop", in: db, now: now, uuid: { UUID() })
      try GroceryItem.insert {
        GroceryItem(id: groceryID, groceryListID: listID, title: "Salt", sortOrder: 0,
          dateCreated: now, dateModified: now)
      }.execute(db)
      try db.execute(sql: """
        INSERT INTO groceryItemSources (id, groceryItemID, origin, mealPlanItemID, ingredientText, dateCreated)
        VALUES (?, ?, 'calendarItem', ?, 'Salt', '2026-01-01 00:00:00.000')
        """, arguments: [sourceID.uuidString.lowercased(), groceryID.uuidString.lowercased(),
          calendarID.uuidString.lowercased()])
    }
    try migrator.migrate(database)
    try database.read { db in
      #expect(try MealPlanItem.find(calendarID).fetchOne(db)?.title == "Broccolini")
      #expect(try MenuItem.find(menuItemID).fetchOne(db)?.title == "Salad")
      let source = try #require(try GroceryItemSource.find(sourceID).fetchOne(db))
      #expect(source.mealPlanItemID == calendarID)
      #expect(source.ingredientText == "Salt")
      #expect(source.noteIngredientID == nil)
      #expect(try MealPlanItemIngredient.fetchCount(db) == 0)
      #expect(try MenuItemIngredient.fetchCount(db) == 0)
    }
  }
}

extension RecipeCoreTests {
  @Suite struct NoteIngredientTests {
    @Test func editsPreserveIDsAndKindsAndCascade() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
      var ids = SampleUUIDSequence(start: 96_000)
      try database.write { db in
        let recipeID = ids.next()
        try Recipe.insert { Recipe(id: recipeID, title: "Rice", dateCreated: now, dateModified: now) }.execute(db)
        let calendarID = try MealCalendarRepository.addNoteItem(title: "Vegetables", notes: "Roast",
          on: now, mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        let menuID = try MenuRepository.addMenu(title: "Week", notes: nil, dayCount: 1,
          in: db, now: now, uuid: { ids.next() })
        let menuItemID = try MenuRepository.addNoteItem(menuID: menuID, title: "Salad", notes: nil,
          dayOffset: 0, mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        for parent in [NoteIngredientParent.mealPlan(calendarID), .menu(menuItemID)] {
          try NoteIngredientRepository.save("1 cup rice\n2 eggs\n2 eggs\n1 lime", for: parent, in: db,
            uuid: { ids.next() })
          let original = try NoteIngredientRepository.lines(for: parent, in: db)
          #expect(original[0].quantity == 1)
          #expect(original[0].unit == "cup")
          #expect(original[0].canonicalName != nil)
          try NoteIngredientRepository.save("2 eggs\n1 cup rice\n3 carrots\n2 eggs", for: parent, in: db,
            uuid: { ids.next() })
          let edited = try NoteIngredientRepository.lines(for: parent, in: db)
          #expect(edited.map(\.originalText) == ["2 eggs", "1 cup rice", "3 carrots", "2 eggs"])
          #expect(edited.map(\.id)[0] == original[1].id)
          #expect(edited.map(\.id)[1] == original[0].id)
          #expect(edited.map(\.id)[3] == original[2].id)
          #expect(!original.map(\.id).contains(edited[2].id))
          #expect(!edited.map(\.id).contains(original[3].id))
        }
        try MealCalendarRepository.saveItem(
          opened: try #require(try MealPlanItem.find(calendarID).fetchOne(db)),
          kind: .recipe,
          recipeID: recipeID,
          title: "",
          on: now,
          mealSlot: .dinner,
          notes: nil,
          ingredients: "",
          openedIngredients: "",
          in: db,
          now: now,
          uuid: UUID.init
        )
        try MenuRepository.saveItem(
          opened: try #require(try MenuItem.find(menuItemID).fetchOne(db)),
          kind: .recipe,
          recipeID: recipeID,
          title: "",
          dayOffset: 0,
          mealSlot: .dinner,
          notes: nil,
          ingredients: "",
          openedIngredients: "",
          in: db,
          now: now,
          uuid: UUID.init
        )
        #expect(try NoteIngredientRepository.lines(for: .mealPlan(calendarID), in: db).isEmpty)
        #expect(try NoteIngredientRepository.lines(for: .menu(menuItemID), in: db).isEmpty)
        #expect(throws: NoteIngredientError.parentIsNotNote) {
          try NoteIngredientRepository.save("1 onion", for: .menu(menuItemID), in: db, uuid: { ids.next() })
        }
        let deleted = try MealCalendarRepository.addNoteItem(title: "Salad", notes: nil, on: now,
          mealSlot: .lunch, in: db, now: now, uuid: { ids.next() })
        try NoteIngredientRepository.save("1 onion", for: .mealPlan(deleted), in: db, uuid: { ids.next() })
        try MealPlanItem.find(deleted).delete().execute(db)
        #expect(try NoteIngredientRepository.lines(for: .mealPlan(deleted), in: db).isEmpty)
      }
    }

    @Test func groceryPathsMergeMeasuresAndRemoveNoteContributions() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_000_000))
      var ids = SampleUUIDSequence(start: 97_000)
      try database.write { db in
        let recipeID = ids.next(), sectionID = ids.next()
        try Recipe.insert { Recipe(id: recipeID, title: "Rice", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        for line in IngredientParser.lines(from: "2 cups rice", recipeID: recipeID, sectionID: sectionID,
          uuid: { ids.next() }) {
          try IngredientLine.insert { line }.execute(db)
        }
        let calendarID = try MealCalendarRepository.addNoteItem(title: "Rice side", notes: nil, on: now,
          mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        try NoteIngredientRepository.save("1 cup rice", for: .mealPlan(calendarID), in: db, uuid: { ids.next() })
        let emptyID = try MealCalendarRepository.addNoteItem(title: "Reminder", notes: nil, on: now,
          mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        let menuID = try MenuRepository.addMenu(title: "Dinner", notes: nil, dayCount: 1,
          in: db, now: now, uuid: { ids.next() })
        let menuItemID = try MenuRepository.addNoteItem(menuID: menuID, title: "Rice side", notes: nil,
          dayOffset: 0, mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        try NoteIngredientRepository.save("1 cup rice", for: .menu(menuItemID), in: db, uuid: { ids.next() })
        let placementID = try MenuRepository.placeMenu(menuID: menuID, startDate: now,
          in: db, now: now, uuid: { ids.next() })
        let listID = try GroceryRepository.addList(title: "Shop", in: db, now: now, uuid: { ids.next() })
        _ = try GroceryRepository.addRecipe(recipeID: recipeID, groceryListID: listID, in: db, now: now,
          uuid: { ids.next() })
        _ = try GroceryRepository.addMealPlanItem(itemID: calendarID, groceryListID: listID, in: db, now: now,
          uuid: { ids.next() })
        let item = try #require(try GroceryItem.fetchAll(db).first { $0.groceryListID == listID })
        #expect(item.quantity == 3)
        let sources = try GroceryItemSource.where { $0.groceryItemID.eq(item.id) }.fetchAll(db)
        let noteSource = try #require(sources.first { $0.mealPlanItemID == calendarID })
        #expect(noteSource.recipeID == nil && noteSource.ingredientLineID == nil)
        #expect(noteSource.noteIngredientID != nil && noteSource.sourceTitle == "Rice side")
        #expect(noteSource.sourceSubtitle == MealPlanItemSlot.dinner.title)
        try GroceryRepository.deleteContribution(containingSourceID: noteSource.id, in: db, now: now)
        #expect(try GroceryItem.find(item.id).fetchOne(db)?.quantity == 2)
        #expect(try GroceryItemSource.find(noteSource.id).fetchOne(db) == nil)
        _ = try GroceryRepository.addMealPlanItem(itemID: calendarID, groceryListID: listID, in: db, now: now,
          uuid: { ids.next() })
        let remainingSources = try GroceryItemSource.where { $0.groceryItemID.eq(item.id) }.fetchAll(db)
        let recipeSource = try #require(remainingSources.first { $0.recipeID == recipeID })
        try GroceryRepository.deleteContribution(containingSourceID: recipeSource.id, in: db, now: now)
        #expect(try GroceryItem.find(item.id).fetchOne(db)?.quantity == 1)
        #expect(throws: GroceryRepositoryError.noShoppableIngredients) {
          try GroceryRepository.addMealPlanItem(itemID: emptyID, groceryListID: listID, in: db, now: now,
            uuid: { ids.next() })
        }
        for (title, add) in [
          ("Menu", { (list: UUID) throws -> [UUID] in
            try GroceryRepository.addMenu(menuID: menuID, groceryListID: list, in: db, now: now, uuid: { ids.next() })
          }),
          ("Placed", { (list: UUID) throws -> [UUID] in
            try GroceryRepository.addMenuPlacement(placementID: placementID, groceryListID: list, in: db, now: now,
              uuid: { ids.next() })
          }),
          ("Single", { (list: UUID) throws -> [UUID] in
            try GroceryRepository.addMenuItem(itemID: menuItemID, groceryListID: list, in: db, now: now,
              uuid: { ids.next() })
          }),
        ] {
          let list = try GroceryRepository.addList(title: title, in: db, now: now, uuid: { ids.next() })
          let itemIDs = try add(list)
          let source = try #require(try GroceryItemSource.fetchAll(db).first { itemIDs.contains($0.groceryItemID) })
          #expect(source.noteIngredientID != nil && source.menuItemID == menuItemID)
          #expect(source.sourceSubtitle == "Rice side")
          if title == "Placed" { #expect(source.menuPlacementID == placementID) }
        }
        let rows = try GroceryCalendarRange.rows(from: now, to: now, in: db)
        #expect(rows.contains { $0.item.id == calendarID })
        #expect(!rows.contains { $0.item.id == emptyID })
        let placed = try #require(rows.first { $0.menuPlacement?.id == placementID })
        let prep = PrepPlanStepRecord(id: ids.next(), menuID: menuID, sortOrder: 0, session: "Day before",
          task: "Prepare rice", sourceDish: menuItemID, workDayOffset: -1)
        let noteDays = GroceryCalendarRange.neededByNoteDayOffsets(from: now, rows: rows, prepSteps: [prep])
        #expect(noteDays[.mealPlan(calendarID)] == 0)
        #expect(noteDays[.menu(menuItemID)] == -1)
        let choices = try GroceryIngredientChoiceRequest(rows: rows).fetch(db)
        #expect(choices.filter { $0.matches(placed) }.count == 1)
        let noteChoice = try #require(choices.first { $0.noteParent == .menu(menuItemID) })
        #expect(noteChoice.lineID == .menuNote(noteChoice.line.id))
        let excluded = try GroceryRepository.addList(title: "Selected", in: db, now: now, uuid: { ids.next() })
        #expect(throws: GroceryRepositoryError.noShoppableIngredients) {
          try GroceryRepository.addMenu(menuID: menuID, groceryListID: excluded, in: db, now: now,
            uuid: { ids.next() }, includedIngredientLineIDs: [.recipe(noteChoice.line.id)])
        }
        _ = try GroceryRepository.addMenu(menuID: menuID, groceryListID: excluded, in: db, now: now,
          uuid: { ids.next() }, includedIngredientLineIDs: [noteChoice.lineID])
        #expect(GroceryCoverageIndex(sources: try GroceryItemSource.fetchAll(db)).contains(placed))
        let list = try GroceryRepository.addList(title: "Range", in: db, now: now, uuid: { ids.next() })
        _ = try GroceryRepository.addMealPlanRows(rows, groceryListID: list, in: db, now: now, uuid: { ids.next() })
        var listItemIDs: Set<UUID> = []
        for item in try GroceryItem.fetchAll(db) where item.groceryListID == list {
          listItemIDs.insert(item.id)
        }
        var rangeSources: [GroceryItemSource] = []
        for source in try GroceryItemSource.fetchAll(db) where listItemIDs.contains(source.groceryItemID) {
          rangeSources.append(source)
        }
        #expect(rangeSources.contains { $0.mealPlanItemID == calendarID && $0.noteIngredientID != nil })
        #expect(rangeSources.contains { $0.menuPlacementID == placementID && $0.noteIngredientID != nil })
      }
    }

    @Test func copiesCarryNewIDsAndBringInRemapsGrocerySources() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_100_000))
      var ids = SampleUUIDSequence(start: 98_000)
      try database.write { db in
        let target = try MenuRepository.addMenu(title: "Week", notes: nil, dayCount: 2,
          in: db, now: now, uuid: { ids.next() })
        _ = try MenuRepository.placeMenu(menuID: target, startDate: now, in: db, now: now, uuid: { ids.next() })
        let sourceMenu = try MenuRepository.addMenu(title: "Side", notes: nil, dayCount: 1,
          in: db, now: now, uuid: { ids.next() })
        let sourceItem = try MenuRepository.addNoteItem(menuID: sourceMenu, title: "Greens", notes: nil,
          dayOffset: 0, mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        try NoteIngredientRepository.save("1 bunch greens", for: .menu(sourceItem), in: db, uuid: { ids.next() })
        let original = try #require(try NoteIngredientRepository.lines(for: .menu(sourceItem), in: db).first)
        let otherPlacement = try MenuRepository.placeMenu(menuID: sourceMenu, startDate: now,
          in: db, now: now, uuid: { ids.next() })
        let loose = try MealCalendarRepository.addNoteItem(title: "Almonds", notes: nil, on: now,
          mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        try NoteIngredientRepository.save("1/4 cup almonds", for: .mealPlan(loose), in: db, uuid: { ids.next() })
        let looseLine = try #require(try NoteIngredientRepository.lines(for: .mealPlan(loose), in: db).first)
        let list = try GroceryRepository.addList(title: "Shop", in: db, now: now, uuid: { ids.next() })
        _ = try GroceryRepository.addMealPlanItem(itemID: loose, groceryListID: list, in: db, now: now,
          uuid: { ids.next() })
        _ = try GroceryRepository.addMenuPlacement(placementID: otherPlacement, groceryListID: list,
          in: db, now: now, uuid: { ids.next() })
        _ = try MenuRepository.bringIn(menuID: target, in: db, now: now, uuid: { ids.next() })
        let items = try MenuItem.where { $0.menuID.eq(target) }.fetchAll(db)
        let greens = try #require(items.first { $0.title == "Greens" })
        let almonds = try #require(items.first { $0.title == "Almonds" })
        let greenLine = try #require(try NoteIngredientRepository.lines(for: .menu(greens.id), in: db).first)
        let almondLine = try #require(try NoteIngredientRepository.lines(for: .menu(almonds.id), in: db).first)
        #expect(greenLine.id != original.id && greenLine.originalText == original.originalText)
        #expect(almondLine.id != looseLine.id && almondLine.originalText == looseLine.originalText)
        let sources = try GroceryItemSource.fetchAll(db)
        #expect(sources.contains { $0.menuItemID == greens.id && $0.noteIngredientID == greenLine.id })
        #expect(sources.contains { $0.menuItemID == almonds.id && $0.noteIngredientID == almondLine.id })
        #expect(try MealPlanItem.find(loose).fetchOne(db) == nil)
      }
    }

    @Test func promotionPrefersStructuredIngredients() throws {
      let now = Date()
      let item = MenuItem(id: UUID(), menuID: UUID(), kind: .note, title: "Broccolini",
        dayOffset: 0, mealSlot: .dinner, notes: "Ingredients:\n1 lime\nMethod:\nRoast.",
        sortOrder: 0, dateCreated: now, dateModified: now)
      let promotion = try #require(MenuNoteRecipePromotion(menuItem: item, ingredientLines: ["1 bunch broccolini"]))
      #expect(promotion.draftRecipe.ingredientLines == ["1 bunch broccolini"])
      #expect(promotion.draftRecipe.instructionLines == ["Roast."])
      #expect(promotion.originalProse.contains("1 bunch broccolini"))
    }
  }
}
