import CustomDump
import Dependencies
import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct MealCalendarDayAgendaTests {
    @Test
    func dayAgendaGroupsLooseRowsBeforeMenuRowsInTheirOriginalOrder() {
      let date = Date(timeIntervalSinceReferenceDate: 805_500_000)
      let menuID = SampleUUIDSequence.uuid(5_700)
      let placement = MenuPlacement(
        id: SampleUUIDSequence.uuid(5_701),
        menuID: menuID,
        startDate: date,
        dateCreated: date,
        dateModified: date
      )
      func row(_ order: Int, fromMenu: Bool) -> MealPlanItemRowData {
        let item = MealPlanItem(
          id: SampleUUIDSequence.uuid(5_710 + order),
          kind: .note,
          title: "Dish \(order)",
          scheduledDate: date,
          mealSlot: .dinner,
          sortOrder: order,
          dateCreated: date,
          dateModified: date
        )
        return MealPlanItemRowData(
          item: item,
          menuPlacement: fromMenu ? placement : nil,
          menuItem: fromMenu ? MenuItem(
            id: item.id,
            menuID: menuID,
            kind: .note,
            title: item.title,
            dayOffset: 0,
            mealSlot: .dinner,
            sortOrder: order,
            dateCreated: date,
            dateModified: date
          ) : nil
        )
      }
      let rows = [row(0, fromMenu: true), row(1, fromMenu: false), row(2, fromMenu: true), row(3, fromMenu: false)]
      let parts = MealPlanItemRowData.partitionForDayAgenda(rows)

      #expect(parts.loose.map(\.id) == [rows[1].id, rows[3].id])
      #expect(parts.menu.map(\.id) == [rows[0].id, rows[2].id])
      #expect(MealPlanItemRowData.partitionForDayAgenda([]).loose.isEmpty)
      #expect(MealPlanItemRowData.partitionForDayAgenda([rows[0]]).loose.isEmpty)
      #expect(MealPlanItemRowData.partitionForDayAgenda([rows[1]]).menu.isEmpty)
    }
  }

  @Suite
  struct MealCalendarTests {
    @Test
    func placementDayArithmeticMatchesGregorianProjectionAcrossDST() throws {
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
      let unnormalizedStart = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7)))
      let startDate = calendar.startOfDay(for: unnormalizedStart)
      let placement = MenuPlacement(
        id: SampleUUIDSequence.uuid(5_990),
        menuID: SampleUUIDSequence.uuid(5_991),
        startDate: startDate,
        dateCreated: startDate,
        dateModified: startDate
      )
      let projectedDays = try (0...3).map { dayOffset in
        try #require(MenuPlacementDay.date(for: dayOffset, from: placement, calendar: calendar))
      }
      for (dayOffset, projectedDate) in projectedDays.enumerated() {
        #expect(calendar.startOfDay(for: projectedDate) == projectedDate)
        #expect(MenuPlacementDay.offset(of: projectedDate, from: placement, calendar: calendar) == dayOffset)
      }
      #expect(projectedDays[2].timeIntervalSince(projectedDays[1]) == 23 * 60 * 60)
    }

    @Test
    func derivesLastCookedFromPastRecipeCalendarItems() throws {
      @Dependency(\.defaultDatabase) var database
      let today = Date(timeIntervalSinceReferenceDate: 803_400_000)
      let olderDate = today.addingTimeInterval(-86_400)
      let newestDate = today.addingTimeInterval(-3_600)
      let futureDate = today.addingTimeInterval(86_400)
      let cookedRecipeID = SampleUUIDSequence.uuid(5_901)
      let futureOnlyRecipeID = SampleUUIDSequence.uuid(5_902)

      try database.write { db in
        for recipe in [
          Recipe(
            id: cookedRecipeID,
            title: "Cooked Recipe",
            dateCreated: today,
            dateModified: today,
          ),
          Recipe(
            id: futureOnlyRecipeID,
            title: "Future Recipe",
            dateCreated: today,
            dateModified: today,
          ),
        ] {
          try Recipe.insert { recipe }.execute(db)
        }
        for item in [
          MealPlanItem(
            id: SampleUUIDSequence.uuid(5_910),
            kind: .recipe,
            recipeID: cookedRecipeID,
            title: "Cooked Recipe",
            scheduledDate: olderDate,
            mealSlot: .dinner,
            sortOrder: 0,
            dateCreated: today,
            dateModified: today
          ),
          MealPlanItem(
            id: SampleUUIDSequence.uuid(5_911),
            kind: .recipe,
            recipeID: cookedRecipeID,
            title: "Cooked Recipe",
            scheduledDate: newestDate,
            mealSlot: .dinner,
            sortOrder: 1,
            dateCreated: today,
            dateModified: today
          ),
          MealPlanItem(
            id: SampleUUIDSequence.uuid(5_912),
            kind: .recipe,
            recipeID: futureOnlyRecipeID,
            title: "Future Recipe",
            scheduledDate: futureDate,
            mealSlot: .dinner,
            sortOrder: 0,
            dateCreated: today,
            dateModified: today
          ),
          MealPlanItem(
            id: SampleUUIDSequence.uuid(5_913),
            kind: .recipe,
            recipeID: cookedRecipeID,
            title: "Cooked Recipe",
            scheduledDate: today,
            mealSlot: .dinner,
            sortOrder: 2,
            dateCreated: today,
            dateModified: today
          ),
        ] {
          try MealPlanItem.insert { item }.execute(db)
        }

        let historyMenuID = SampleUUIDSequence.uuid(5_930)
        let historyMenu = Menu(
          id: historyMenuID,
          title: "History Menu",
          dayCount: 1,
          dateCreated: today,
          dateModified: today
        )
        try Menu.insert { historyMenu }.execute(db)
        let historyMenuItem = MenuItem(
          id: SampleUUIDSequence.uuid(5_940),
          menuID: historyMenuID,
          kind: .recipe,
          recipeID: cookedRecipeID,
          title: "Cooked Recipe",
          dayOffset: 0,
          mealSlot: .dinner,
          sortOrder: 0,
          dateCreated: today,
          dateModified: today
        )
        try MenuItem.insert { historyMenuItem }.execute(db)
        let pastPlacementDates = [olderDate, newestDate, futureDate]
        for (index, date) in pastPlacementDates.enumerated() {
          let placement = MenuPlacement(
            id: SampleUUIDSequence.uuid(5_931 + index),
            menuID: historyMenuID,
            startDate: date,
            dateCreated: today,
            dateModified: today
          )
          try MenuPlacement.insert { placement }.execute(db)
        }

        let batch = try RecipeCookingHistory.lastCookedValues(onOrBefore: today, in: db)
        let batchCooked = try #require(batch[cookedRecipeID])
        expectNoDifference(batchCooked.lastCookedAt, today)
        expectNoDifference(batchCooked.timesCooked, 5)
        #expect(!batch.keys.contains(futureOnlyRecipeID))
        let singleCookedValue = try RecipeCookingHistory.lastCookedValue(
          for: cookedRecipeID,
          onOrBefore: today,
          in: db
        )
        let singleCooked = try #require(singleCookedValue)
        expectNoDifference(singleCooked.lastCookedAt, today)
        expectNoDifference(singleCooked.timesCooked, 5)
        let singleFuture = try RecipeCookingHistory.lastCookedValue(
          for: futureOnlyRecipeID,
          onOrBefore: today,
          in: db
        )
        #expect(singleFuture.map { _ in false } ?? true)

        let browserRecipes = try RecipeBrowserDataRequest(today: today).fetch(db).recipes
        let browserCookedRecipe = try #require(browserRecipes.first { $0.id == cookedRecipeID })
        expectNoDifference(browserCookedRecipe.lastCookedAt, today)
        expectNoDifference(browserCookedRecipe.timesCooked, 5)
        let browserFutureRecipe = try #require(browserRecipes.first { $0.id == futureOnlyRecipeID })
        expectNoDifference(browserFutureRecipe.lastCookedAt, nil)
        expectNoDifference(browserFutureRecipe.timesCooked, 0)
      }
    }

    @Test
    func addsRecipeAndNoteItemsToMealCalendar() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 803_000_000)
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 803_100_000)
      let recipeID = SampleUUIDSequence.uuid(5_001)
      let ingredientSectionID = SampleUUIDSequence.uuid(5_002)
      var uuids = SampleUUIDSequence(start: 5_100)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Planner Chicken",
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try IngredientSection.insert {
          IngredientSection(
            id: ingredientSectionID,
            recipeID: recipeID,
            name: nil,
            sortOrder: 0
          )
        }
        .execute(db)
        try IngredientLine.insert {
          IngredientLine(
            id: SampleUUIDSequence.uuid(5_003),
            recipeID: recipeID,
            sectionID: ingredientSectionID,
            originalText: "1 pound chicken thighs",
            sortOrder: 0
          )
        }
        .execute(db)

        let recipeItemID = try MealCalendarRepository.addRecipeItem(
          recipeID: recipeID,
          on: scheduledDate,
          mealSlot: .dinner,
          notes: "Serve with slaw",
          in: db,
          now: now,
          uuid: { uuids.next() }
        )
        let noteItemID = try MealCalendarRepository.addNoteItem(
          title: "Use leftovers",
          notes: "Fold into lunch bowls.",
          on: scheduledDate,
          mealSlot: .dinner,
          in: db,
          now: now,
          uuid: { uuids.next() }
        )

        let rows = try MealCalendarRequest().fetch(db)
          .filter { $0.item.scheduledDate == scheduledDate }

        expectNoDifference(rows.map(\.item.id), [recipeItemID, noteItemID])
        expectNoDifference(rows.map(\.item.kind), [.recipe, .note])
        expectNoDifference(rows.map(\.displayTitle), ["Planner Chicken", "Use leftovers"])
        expectNoDifference(rows.map(\.item.sortOrder), [0, 1])
        expectNoDifference(rows.first?.recipe?.id, recipeID)
        expectNoDifference(rows.first?.recipeIngredientLines, ["1 pound chicken thighs"])
        expectNoDifference(rows.first?.item.title, "Planner Chicken")
        expectNoDifference(rows.last?.recipe, nil)
      }
    }

    @Test
    func mealPlanChatContextSerializesSelectedDaySummariesAndMakeAhead() {
      let recipeID = SampleUUIDSequence.uuid(5_401)
      let recipeItemID = SampleUUIDSequence.uuid(5_402)
      let noteItemID = SampleUUIDSequence.uuid(5_403)
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 805_500_000)
      let now = Date(timeIntervalSinceReferenceDate: 805_600_000)
      let context = MealPlanChatContext(
        title: "Tuesday, July 8",
        rows: [
          MealPlanItemRowData(
            item: MealPlanItem(
              id: noteItemID,
              kind: .note,
              title: "Buy ice",
              scheduledDate: scheduledDate,
              mealSlot: .snack,
              notes: "For drinks.",
              sortOrder: 1,
              dateCreated: now,
              dateModified: now
            )
          ),
          MealPlanItemRowData(
            item: MealPlanItem(
              id: recipeItemID,
              kind: .recipe,
              recipeID: recipeID,
              title: "Soy Chicken",
              scheduledDate: scheduledDate,
              mealSlot: .dinner,
              notes: "Serve sliced.",
              sortOrder: 0,
              dateCreated: now,
              dateModified: now
            ),
            recipe: Recipe(
              id: recipeID,
              title: "Soy Chicken",
              prepTimeMinutes: 20,
              cookTimeMinutes: 45,
              totalTimeMinutes: 65,
              dateCreated: now,
              dateModified: now,
              makeAhead: "Marinate the chicken overnight.\nBring to room temperature before grilling."
            ),
            recipeIngredientLines: [
              "2 pounds chicken thighs",
              "1/2 cup soy sauce",
              "4 cloves garlic"
            ]
          )
        ]
      )

      let serialized = RecipeChatContext.mealPlan(context).serialized()

      #expect(serialized.contains("- Date: Tuesday, July 8"))
      #expect(serialized.contains("- Meal plan item ID: meal:\(recipeItemID.uuidString)"))
      #expect(serialized.contains("- Kind: Recipe"))
      #expect(serialized.contains("- Meal slot: Dinner"))
      #expect(serialized.contains("- Prep time: 20 minutes"))
      #expect(serialized.contains("    - 2 pounds chicken thighs"))
      #expect(serialized.contains("- Meal plan item notes: Serve sliced."))
      #expect(serialized.contains("- Buy ice"))
      #expect(serialized.contains("- Kind: Note"))
      #expect(!serialized.contains("For drinks.\n  - Existing recipe make-ahead note"))
      #expect(
        serialized.contains(
          "Existing recipe make-ahead note, verbatim:\n"
            + "Marinate the chicken overnight.\n"
            + "Bring to room temperature before grilling."
        )
      )
    }

    @Test
    func mealPlanChatContextNotesBudgetTruncation() {
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 805_650_000)
      let now = Date(timeIntervalSinceReferenceDate: 805_660_000)
      let rows = (0..<10).map { index in
        let recipeID = SampleUUIDSequence.uuid(5_500 + index)
        return MealPlanItemRowData(
          item: MealPlanItem(
            id: SampleUUIDSequence.uuid(5_600 + index),
            kind: .recipe,
            recipeID: recipeID,
            title: "Dish \(index)",
            scheduledDate: scheduledDate,
            mealSlot: .dinner,
            sortOrder: index,
            dateCreated: now,
            dateModified: now
          ),
          recipe: Recipe(
            id: recipeID,
            title: "Dish \(index)",
            dateCreated: now,
            dateModified: now
          ),
          recipeIngredientLines: [
            "long ingredient \(index)-0 with enough words to matter",
            "long ingredient \(index)-1 with enough words to matter",
            "long ingredient \(index)-2 with enough words to matter",
            "long ingredient \(index)-3 with enough words to matter"
          ]
        )
      }
      let context = MealPlanChatContext(
        title: "Tuesday, July 8",
        rows: rows
      )

      let serialized = context.serialized(characterBudget: 900)

      #expect(serialized.count <= 900)
      #expect(serialized.contains("Ingredient lists were omitted to stay within the context budget."))
      #expect(
        serialized.contains("lower-priority meal plan item(s) were omitted to stay within the context budget.")
      )
      #expect(serialized.contains("- Dish 0"))
      #expect(!serialized.contains("- Dish 9"))
    }

    @Test
    func addsMultipleRecipeItemsToMealCalendar() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 803_050_000)
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 803_150_000)
      let firstRecipeID = SampleUUIDSequence.uuid(5_201)
      let secondRecipeID = SampleUUIDSequence.uuid(5_202)
      var uuids = SampleUUIDSequence(start: 5_300)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: firstRecipeID,
            title: "Planner Chicken",
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try Recipe.insert {
          Recipe(
            id: secondRecipeID,
            title: "Rice Pilaf",
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)

        let itemIDs = try MealCalendarRepository.addRecipeItems(
          recipeIDs: [firstRecipeID, secondRecipeID],
          on: scheduledDate,
          mealSlot: .dinner,
          notes: "Company dinner",
          in: db,
          now: now,
          uuid: { uuids.next() }
        )

        let rows = try MealCalendarRequest().fetch(db)
          .filter { itemIDs.contains($0.item.id) }

        expectNoDifference(rows.map(\.item.id), itemIDs)
        expectNoDifference(rows.map(\.item.recipeID), [firstRecipeID, secondRecipeID].map(Optional.some))
        expectNoDifference(rows.map(\.displayTitle), ["Planner Chicken", "Rice Pilaf"])
        expectNoDifference(rows.map(\.item.notes), ["Company dinner", "Company dinner"])
        expectNoDifference(rows.map(\.item.sortOrder), [0, 1])
      }
    }

    @Test
    func updatesMealCalendarItems() throws {
      @Dependency(\.defaultDatabase) var database
      let createdAt = Date(timeIntervalSinceReferenceDate: 803_600_000)
      let modifiedAt = Date(timeIntervalSinceReferenceDate: 803_700_000)
      let secondModifiedAt = Date(timeIntervalSinceReferenceDate: 803_800_000)
      let originalDate = Date(timeIntervalSinceReferenceDate: 803_900_000)
      let movedDate = Date(timeIntervalSinceReferenceDate: 804_000_000)
      let originalRecipeID = SampleUUIDSequence.uuid(8_001)
      let updatedRecipeID = SampleUUIDSequence.uuid(8_002)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: originalRecipeID,
            title: "Original Chicken",
            dateCreated: createdAt,
            dateModified: createdAt
          )
        }
        .execute(db)
        try Recipe.insert {
          Recipe(
            id: updatedRecipeID,
            title: "Updated Chicken",
            dateCreated: createdAt,
            dateModified: createdAt
          )
        }
        .execute(db)

        _ = try MealCalendarRepository.addNoteItem(
          title: "Existing lunch",
          notes: nil,
          on: movedDate,
          mealSlot: .lunch,
          in: db,
          now: createdAt,
          uuid: { SampleUUIDSequence.uuid(8_100) }
        )
        let itemID = try MealCalendarRepository.addRecipeItem(
          recipeID: originalRecipeID,
          on: originalDate,
          mealSlot: .dinner,
          notes: "Old notes",
          in: db,
          now: createdAt,
          uuid: { SampleUUIDSequence.uuid(8_101) }
        )

        try MealCalendarRepository.saveItem(
          opened: try #require(try MealPlanItem.find(itemID).fetchOne(db)), kind: .recipe,
          recipeID: updatedRecipeID, title: "", on: movedDate,
          mealSlot: .lunch, notes: "  Serve with rice  ", ingredients: "",
          openedIngredients: "", in: db, now: modifiedAt, uuid: UUID.init
        )

        let recipeRow = try #require(try MealCalendarRequest().fetch(db).first { $0.item.id == itemID })
        expectNoDifference(recipeRow.item.kind, .recipe)
        expectNoDifference(recipeRow.item.recipeID, updatedRecipeID)
        expectNoDifference(recipeRow.item.title, "Updated Chicken")
        expectNoDifference(recipeRow.item.scheduledDate, movedDate)
        expectNoDifference(recipeRow.item.mealSlot, .lunch)
        expectNoDifference(recipeRow.item.notes, "Serve with rice")
        expectNoDifference(recipeRow.item.sortOrder, 1)
        expectNoDifference(recipeRow.item.dateCreated, createdAt)
        expectNoDifference(recipeRow.item.dateModified, modifiedAt)
        expectNoDifference(recipeRow.recipe?.id, updatedRecipeID)

        try MealCalendarRepository.saveItem(
          opened: try #require(try MealPlanItem.find(itemID).fetchOne(db)), kind: .note,
          recipeID: nil, title: "  Leftovers  ", on: originalDate,
          mealSlot: .snack, notes: "   ", ingredients: "",
          openedIngredients: "", in: db, now: secondModifiedAt, uuid: UUID.init
        )

        let noteRow = try #require(try MealCalendarRequest().fetch(db).first { $0.item.id == itemID })
        expectNoDifference(noteRow.item.kind, .note)
        expectNoDifference(noteRow.item.recipeID, nil)
        expectNoDifference(noteRow.item.title, "Leftovers")
        expectNoDifference(noteRow.item.scheduledDate, originalDate)
        expectNoDifference(noteRow.item.mealSlot, .snack)
        expectNoDifference(noteRow.item.notes, nil)
        expectNoDifference(noteRow.item.sortOrder, 0)
        expectNoDifference(noteRow.item.dateCreated, createdAt)
        expectNoDifference(noteRow.item.dateModified, secondModifiedAt)
        expectNoDifference(noteRow.recipe, nil)
      }
    }

    @Test
    func rejectsInvalidMealCalendarItems() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 803_200_000)
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 803_300_000)

      try database.write { db in
        do {
          _ = try MealCalendarRepository.addRecipeItem(
            recipeID: SampleUUIDSequence.uuid(6_001),
            on: scheduledDate,
            mealSlot: .dinner,
            notes: nil,
            in: db,
            now: now,
            uuid: { SampleUUIDSequence.uuid(6_100) }
          )
          #expect(Bool(false), "Expected missing recipe to be rejected.")
        } catch let error as MealCalendarRepositoryError {
          expectNoDifference(error, .recipeNotFound(SampleUUIDSequence.uuid(6_001)))
        }

        do {
          _ = try MealCalendarRepository.addNoteItem(
            title: "   ",
            notes: "No title",
            on: scheduledDate,
            mealSlot: .snack,
            in: db,
            now: now,
            uuid: { SampleUUIDSequence.uuid(6_101) }
          )
          #expect(Bool(false), "Expected empty note title to be rejected.")
        } catch let error as MealCalendarRepositoryError {
          expectNoDifference(error, .emptyTitle)
        }

        do {
          let missing = MealPlanItem(
            id: SampleUUIDSequence.uuid(6_002), kind: .note, title: "Missing", scheduledDate: scheduledDate,
            mealSlot: .snack, sortOrder: 0, dateCreated: now, dateModified: now
          )
          try MealCalendarRepository.saveItem(
            opened: missing, kind: .note, recipeID: nil, title: "Missing", on: scheduledDate,
            mealSlot: .snack, notes: nil, ingredients: "", openedIngredients: "",
            in: db, now: now, uuid: UUID.init
          )
          #expect(Bool(false), "Expected missing meal plan item to be rejected.")
        } catch let error as MealCalendarRepositoryError {
          expectNoDifference(error, .itemNotFound(SampleUUIDSequence.uuid(6_002)))
        }
      }
    }

    @Test
    func deletesMealCalendarItems() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 803_400_000)
      let scheduledDate = Date(timeIntervalSinceReferenceDate: 803_500_000)

      try database.write { db in
        let itemID = try MealCalendarRepository.addNoteItem(
          title: "Freezer dinner",
          notes: nil,
          on: scheduledDate,
          mealSlot: .dinner,
          in: db,
          now: now,
          uuid: { SampleUUIDSequence.uuid(7_001) }
        )

        try MealCalendarRepository.deleteItem(itemID: itemID, in: db)

        let rows = try MealCalendarRequest().fetch(db)
        expectNoDifference(rows.contains { $0.item.id == itemID }, false)
      }
    }
  }
}
