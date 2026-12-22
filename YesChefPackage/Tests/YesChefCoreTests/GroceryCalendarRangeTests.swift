import Dependencies
import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryCalendarRangeTests {
    @Test
    func reorderPreservesUnchangedRowsAndMovesAcrossSlots() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_000_000)
      let later = now.addingTimeInterval(60)
      var ids = SampleUUIDSequence(start: 91_000)
      try database.write { db in
        func add(_ title: String, _ slot: MealPlanItemSlot) throws -> UUID {
          try MealCalendarRepository.addNoteItem(title: title, notes: nil, on: now, mealSlot: slot,
            in: db, now: now, uuid: { ids.next() })
        }
        let first = try add("First", .dinner)
        let second = try add("Second", .dinner)
        let third = try add("Third", .dinner)
        let lunch = try add("Lunch", .lunch)
        try MealCalendarRepository.reorderItems(itemIDs: [third], destinationDay: now,
          destinationSlot: .dinner, before: first, in: db, now: later)
        let rows = try MealPlanItem.fetchAll(db)
        #expect(rows.first { $0.id == third }?.dateModified == later)
        #expect(rows.first { $0.id == lunch }?.dateModified == now)
        #expect(rows.filter { $0.mealSlot == .dinner }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
          == [third, first, second])
        try MealCalendarRepository.reorderItems(itemIDs: [lunch], destinationDay: now,
          destinationSlot: .dinner, before: third, in: db, now: later)
        #expect(try MealPlanItem.find(lunch).fetchOne(db)?.mealSlot == .dinner)
        #expect(throws: MealCalendarRepositoryError.self) {
          try MealCalendarRepository.reorderItems(itemIDs: [SampleUUIDSequence.uuid(91_099)], destinationDay: now,
            destinationSlot: .dinner, before: nil, in: db, now: later)
        }
      }
    }

    @Test
    func coverageMatchesPlacementOrWholeMenu() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_100_000)
      var ids = SampleUUIDSequence(start: 91_100)
      try database.write { db in
        let recipeID = ids.next()
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
        let looseID = try MealCalendarRepository.addRecipeItem(recipeID: recipeID, on: now, mealSlot: .dinner,
          notes: nil, in: db, now: now, uuid: { ids.next() })
        let menuID = try MenuRepository.addMenu(title: "Holiday", notes: nil, dayCount: 2,
          in: db, now: now, uuid: { ids.next() })
        let itemID = try MenuRepository.addRecipeItem(menuID: menuID, recipeID: recipeID, dayOffset: 1,
          mealSlot: .dinner, notes: nil, in: db, now: now, uuid: { ids.next() })
        let placement = try MenuRepository.placeMenu(menuID: menuID, startDate: now,
          in: db, now: now, uuid: { ids.next() })
        let other = try MenuRepository.placeMenu(menuID: menuID, startDate: now.addingTimeInterval(172_800),
          in: db, now: now, uuid: { ids.next() })
        let rows = try MealCalendarRequest().fetch(db)
        let loose = try #require(rows.first { $0.id == .manual(looseID) })
        let placed = try #require(rows.first { $0.id == .menu(placementID: placement, itemID: itemID) })
        let otherRow = try #require(rows.first { $0.id == .menu(placementID: other, itemID: itemID) })
        let source = GroceryItemSource(id: ids.next(), groceryItemID: ids.next(), origin: .menuPlacement,
          menuItemID: itemID, menuPlacementID: placement, dateCreated: now)
        let index = GroceryCoverageIndex(sources: [source])
        for row in [loose, placed, otherRow] {
          #expect(index.contains(row) == GroceryCoverage.matches(row, source: source))
        }
        #expect(GroceryCoverage.matches(placed, source: source))
        #expect(!GroceryCoverage.matches(otherRow, source: source))
        var wholeMenu = source
        wholeMenu.menuPlacementID = nil
        #expect(GroceryCoverage.matches(otherRow, source: wholeMenu))
        #expect(GroceryCoverageIndex(sources: [wholeMenu]).contains(otherRow))
        var calendarSource = source
        calendarSource.mealPlanItemID = looseID
        #expect(GroceryCoverage.matches(loose, source: calendarSource))
        #expect(GroceryCoverageIndex(sources: [calendarSource]).contains(loose))
        #expect(GroceryCalendarRange.neededByDayOffsets(from: now, rows: [loose], prepSteps: [])[recipeID] == 0)
        let prep = PrepPlanStepRecord(id: ids.next(), menuID: menuID, sortOrder: 0,
          session: "Day before", task: "Chop", sourceDish: itemID, workDayOffset: -1)
        #expect(GroceryCalendarRange.neededByDayOffsets(from: now, rows: [loose, placed], prepSteps: [prep])[recipeID] == -1)

        let sectionID = ids.next()
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        let lineID = ids.next()
        try IngredientLine.insert {
          IngredientLine(id: lineID, recipeID: recipeID, sectionID: sectionID,
            originalText: "1 onion", item: "onion", sortOrder: 0)
        }.execute(db)
        let listID = try GroceryRepository.addList(title: "Christmas", in: db, now: now, uuid: { ids.next() })
        #expect(throws: GroceryRepositoryError.self) {
          try GroceryRepository.addMealPlanRows([loose], groceryListID: listID, in: db, now: now,
            uuid: { ids.next() }, includedIngredientLineIDs: [])
        }
        #expect(!GroceryCoverageIndex(sources: try GroceryItemSource.fetchAll(db)).contains(loose))
        let groceryID = try GroceryRepository.addCustomItem(title: "Onion", groceryListID: listID,
          in: db, now: now, uuid: { ids.next() })
        let storedSource = GroceryItemSource(id: ids.next(), groceryItemID: groceryID, origin: .calendarItem,
          mealPlanItemID: looseID, dateCreated: now)
        try GroceryItemSource.insert { storedSource }.execute(db)
        func coverage() throws -> [MealPlanItemRowID: [String]] {
          try GroceryCoverage.listTitles(for: [loose], sources: GroceryItemSource.fetchAll(db),
            lists: GroceryList.fetchAll(db), items: GroceryItem.fetchAll(db))
        }
        #expect(try coverage()[loose.id] == ["Christmas"])
        try GroceryRepository.updatePurchasedState(itemID: groceryID, isPurchased: true, in: db, now: now)
        _ = try GroceryRepository.clearPurchasedItems(groceryListID: listID, in: db)
        #expect(try coverage()[loose.id] == nil)
        #expect(try !GroceryCoverageIndex(sources: GroceryItemSource.fetchAll(db)).contains(loose))

      }
    }

    @Test
    func reorderPreservesDisplayTiesAndProjectedRows() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_200_000)
      let later = now.addingTimeInterval(60)
      var ids = SampleUUIDSequence(start: 92_500)
      try database.write { db in
        func add(_ title: String, id: Int, slot: MealPlanItemSlot, order: Int) throws {
          let item = MealPlanItem(id: SampleUUIDSequence.uuid(id), kind: .note, title: title,
            scheduledDate: now, mealSlot: slot, sortOrder: order, dateCreated: now, dateModified: now)
          try MealPlanItem.insert { item }.execute(db)
        }
        try add("Salad", id: 92_001, slot: .dinner, order: 0)
        try add("Bread", id: 92_099, slot: .dinner, order: 0)
        try add("Move", id: 92_002, slot: .dinner, order: 2)
        try add("Lunch A", id: 92_003, slot: .lunch, order: 0)
        try add("Lunch B", id: 92_004, slot: .lunch, order: 1)
        let menu = try MenuRepository.addMenu(title: "Party", notes: nil, dayCount: 1,
          in: db, now: now, uuid: { ids.next() })
        let menuItem = try MenuRepository.addNoteItem(menuID: menu, title: "Menu dish", notes: nil,
          dayOffset: 0, mealSlot: .dinner, in: db, now: now, uuid: { ids.next() })
        _ = try MenuRepository.placeMenu(menuID: menu, startDate: now, in: db, now: now, uuid: { ids.next() })
        try MealCalendarRepository.reorderItems(itemIDs: [SampleUUIDSequence.uuid(92_002)], destinationDay: now,
          destinationSlot: .dinner, before: nil, in: db, now: later)
        var rows = try MealCalendarRequest().fetch(db)
        #expect(rows.filter { !$0.isFromMenu && $0.item.mealSlot == .dinner }.map(\.displayTitle)
          == ["Bread", "Salad", "Move"])
        #expect(rows.contains { $0.isFromMenu && $0.menuItem?.id == menuItem })
        try MealCalendarRepository.reorderItems(itemIDs: [SampleUUIDSequence.uuid(92_004)], destinationDay: now,
          destinationSlot: .dinner, before: SampleUUIDSequence.uuid(92_099), in: db, now: later)
        rows = try MealCalendarRequest().fetch(db)
        #expect(rows.filter { !$0.isFromMenu && $0.item.mealSlot == .dinner }.map(\.displayTitle)
          == ["Lunch B", "Bread", "Salad", "Move"])
        #expect(rows.filter { $0.item.mealSlot == .lunch }.map(\.item.sortOrder) == [0])
        #expect(throws: MealCalendarRepositoryError.self) {
          try MealCalendarRepository.reorderItems(itemIDs: [menuItem], destinationDay: now,
            destinationSlot: .dinner, before: nil, in: db, now: later)
        }
      }
      let reloaded = try database.read { db in try MealCalendarRequest().fetch(db) }
      let dinner = reloaded.filter { $0.item.mealSlot == .dinner }
      let agenda = MealPlanItemRowData.partitionForDayAgenda(dinner)
      #expect(agenda.loose.map(\.displayTitle) == ["Lunch B", "Bread", "Salad", "Move"])
      #expect(agenda.menu.map(\.displayTitle) == ["Menu dish"])
    }

    @Test
    func rangeUsesOnlyInRangeDishesAndEarliestPrepOrServiceDay() throws {
      @Dependency(\.defaultDatabase) var database
      let calendar = Calendar.current
      func day(_ number: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number))!
      }
      var ids = SampleUUIDSequence(start: 93_000)
      try database.write { db in
        let recipe = ids.next()
        try Recipe.insert { Recipe(id: recipe, title: "Soup", dateCreated: day(19), dateModified: day(19)) }.execute(db)
        for date in [day(20), day(22), day(27)] {
          _ = try MealCalendarRepository.addRecipeItem(recipeID: recipe, on: date, mealSlot: .dinner,
            notes: nil, in: db, now: day(19), uuid: { ids.next() })
        }
        let menu = try MenuRepository.addMenu(title: "Holiday", notes: nil, dayCount: 2,
          in: db, now: day(19), uuid: { ids.next() })
        let dish = try MenuRepository.addRecipeItem(menuID: menu, recipeID: recipe, dayOffset: 0,
          mealSlot: .dinner, notes: nil, in: db, now: day(19), uuid: { ids.next() })
        _ = try MenuRepository.addRecipeItem(menuID: menu, recipeID: recipe, dayOffset: 1,
          mealSlot: .lunch, notes: nil, in: db, now: day(19), uuid: { ids.next() })
        _ = try MenuRepository.placeMenu(menuID: menu, startDate: day(19), in: db, now: day(19), uuid: { ids.next() })
        let placement = try MenuRepository.placeMenu(menuID: menu, startDate: day(24),
          in: db, now: day(19), uuid: { ids.next() })
        let rows = try GroceryCalendarRange.rows(from: day(20), to: day(27), in: db)
        #expect(!rows.contains { calendar.isDate($0.item.scheduledDate, inSameDayAs: day(19)) })
        #expect(rows.contains { $0.menuPlacement?.id == placement })
        let prep = PrepPlanStepRecord(id: ids.next(), menuID: menu, sortOrder: 0,
          session: "Day before", task: "Chop", sourceDish: dish, workDayOffset: -1)
        #expect(GroceryCalendarRange.neededByDayOffsets(from: day(20), rows: rows, prepSteps: [prep])[recipe] == 0)
        let placedRows = rows.filter { $0.menuPlacement?.id == placement }
        #expect(GroceryCalendarRange.neededByDayOffsets(from: day(20), rows: placedRows, prepSteps: [prep])[recipe] == 3)
        let loose = rows.filter { !$0.isFromMenu && !calendar.isDate($0.item.scheduledDate, inSameDayAs: day(20)) }
        #expect(GroceryCalendarRange.neededByDayOffsets(from: day(20), rows: loose, prepSteps: [])[recipe] == 2)
      }
    }
  }
}
