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
        #expect(GroceryCoverage.matches(placed, source: source))
        #expect(!GroceryCoverage.matches(otherRow, source: source))
        var wholeMenu = source
        wholeMenu.menuPlacementID = nil
        #expect(GroceryCoverage.matches(otherRow, source: wholeMenu))
        var calendarSource = source
        calendarSource.mealPlanItemID = looseID
        #expect(GroceryCoverage.matches(loose, source: calendarSource))
        #expect(GroceryCalendarRange.neededByDayOffsets(from: now, rows: [loose], prepSteps: [])[recipeID] == 0)
        let prep = PrepPlanStepRecord(id: ids.next(), menuID: menuID, sortOrder: 0,
          session: "Day before", task: "Chop", sourceDish: itemID, workDayOffset: -1)
        #expect(GroceryCalendarRange.neededByDayOffsets(from: now, rows: [loose, placed], prepSteps: [prep])[recipeID] == -1)

        let listID = try GroceryRepository.addList(title: "Christmas", in: db, now: now, uuid: { ids.next() })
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

      }
    }
  }
}
