import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct GroceryTripModelTests {
  @Test
  func calendarDaySelectionPresentsIngredientSheetWithoutWritingGroceries() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let recipeID = SampleUUIDSequence.uuid(90_650)
    let sectionID = SampleUUIDSequence.uuid(90_651)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Calendar dinner", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: SampleUUIDSequence.uuid(90_652), recipeID: recipeID, sectionID: sectionID,
            originalText: "1 onion", item: "onion", sortOrder: 0)
        }.execute(db)
        _ = try MealCalendarRepository.addRecipeItem(
          recipeID: recipeID,
          on: now,
          mealSlot: .dinner,
          notes: nil,
          in: db,
          now: now,
          uuid: { SampleUUIDSequence.uuid(90_653) }
        )
      }
      let rows = try await database.read { db in try MealCalendarRequest().fetch(db) }
      let model = GroceryLibraryModel()
      await model.selectCalendarRangeButtonTapped(from: rows[0].item.scheduledDate, to: rows[0].item.scheduledDate).value
      if case .selectIngredients = model.destination {
        #expect(true)
      } else {
        Issue.record("Calendar day selection should present the ingredient sheet")
      }
      #expect(try await database.read { db in try GroceryItem.fetchAll(db).isEmpty })
    }
  }

  @Test
  func splitMenuAddWritesBothListsAndOnlySwitchedNames() throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_700_000)
    let menuID = SampleUUIDSequence.uuid(90_701)
    let onionRecipeID = SampleUUIDSequence.uuid(90_702)
    let otherRecipeID = SampleUUIDSequence.uuid(90_703)
    let onionLineID = SampleUUIDSequence.uuid(90_704)
    let cilantroLineID = SampleUUIDSequence.uuid(90_705)
    let turkeyLineID = SampleUUIDSequence.uuid(90_706)
    let secondOnionLineID = SampleUUIDSequence.uuid(90_711)
    let onionSectionID = SampleUUIDSequence.uuid(90_707)
    let otherSectionID = SampleUUIDSequence.uuid(90_708)

    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
      $0.continuousClock = ContinuousClock()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        try Menu.insert { Menu(id: menuID, title: "Thanksgiving", dayCount: 2, dateCreated: now, dateModified: now) }.execute(db)
        try Recipe.insert { Recipe(id: onionRecipeID, title: "Onion side", dateCreated: now, dateModified: now) }.execute(db)
        try Recipe.insert { Recipe(id: otherRecipeID, title: "Turkey dinner", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: onionSectionID, recipeID: onionRecipeID, sortOrder: 0) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: otherSectionID, recipeID: otherRecipeID, sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: onionLineID, recipeID: onionRecipeID, sectionID: onionSectionID,
            originalText: "2 onions", quantity: 2, quantityText: "2", item: "onions", sortOrder: 0)
        }.execute(db)
        for (id, text, item, order) in [
          (cilantroLineID, "1 bunch cilantro", "cilantro", 0),
          (turkeyLineID, "1 turkey", "turkey", 1),
        ] {
          try IngredientLine.insert {
            IngredientLine(id: id, recipeID: otherRecipeID, sectionID: otherSectionID,
              originalText: text, item: item, sortOrder: order)
          }.execute(db)
        }
        try IngredientLine.insert {
          IngredientLine(id: secondOnionLineID, recipeID: otherRecipeID, sectionID: otherSectionID,
            originalText: "3 onions", quantity: 3, quantityText: "3", item: "onions", sortOrder: -1)
        }.execute(db)
        try MenuItem.insert {
          MenuItem(id: SampleUUIDSequence.uuid(90_709), menuID: menuID, kind: .recipe, recipeID: onionRecipeID,
            title: "Onion side", dayOffset: 0, mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now)
        }.execute(db)
        try MenuItem.insert {
          MenuItem(id: SampleUUIDSequence.uuid(90_710), menuID: menuID, kind: .recipe, recipeID: otherRecipeID,
            title: "Turkey dinner", dayOffset: 1, mealSlot: .dinner, sortOrder: 1, dateCreated: now, dateModified: now)
        }.execute(db)
      }

      let choices = try database.read { db in
        try GroceryIngredientChoiceRequest(recipeIDs: [onionRecipeID, otherRecipeID]).fetch(db)
      }
      let model = GroceryLibraryModel()
      let defaultTrips: [String: GroceryTrip] = ["onion": .advance, "cilantro": .advance, "turkey": .fresh]
      #expect(model.confirmIngredientSelectionButtonTapped(
        context: GroceryIngredientSelectionContext(source: .menu(menuID), title: "Thanksgiving", subtitle: "Menu"),
        selectedIngredientLineIDs: Set(choices.map(\.lineID)),
        mealRows: [],
        choices: choices,
        tripByLineID: Dictionary(uniqueKeysWithValues: choices.map { choice in
          (choice.lineID, defaultTrips[choice.line.canonicalIngredientName ?? ""] ?? .fresh)
        }),
        switches: ["cilantro": .advance]
      ))

      let lists = try database.read { db in try GroceryList.fetchAll(db) }
      #expect(lists.map(\.title).sorted() == ["Thanksgiving — Advance", "Thanksgiving — Fresh"])
      #expect(model.selectedListID == lists.first(where: { $0.title.hasSuffix("Advance") })?.id)
      let items = try database.read { db in try GroceryItem.fetchAll(db) }
      let advanceItems = items.filter { $0.groceryListID == model.selectedListID }
      #expect(advanceItems.map(\.title).sorted() == ["cilantro", "onions"])
      #expect(advanceItems.filter { $0.title == "onions" }.count == 1)
      let assignments = try database.read { db in try GroceryTripAssignment.fetchAll(db) }
      #expect(assignments.count == 1)
      #expect(assignments.first?.canonicalName == "cilantro")
      #expect(assignments.first?.trip == .advance)

      #expect(model.confirmIngredientSelectionButtonTapped(
        context: GroceryIngredientSelectionContext(source: .menu(menuID), title: "Thanksgiving", subtitle: "Menu"),
        selectedIngredientLineIDs: Set(choices.map(\.lineID)),
        mealRows: [],
        choices: choices
      ))
      let listsAfterUnsplitAdd = try database.read { db in try GroceryList.fetchAll(db) }
      #expect(listsAfterUnsplitAdd.map(\.title).sorted() == ["Thanksgiving — Advance", "Thanksgiving — Fresh"])
      #expect(model.selectedListID == lists.first(where: { $0.title.hasSuffix("Advance") })?.id)

      let dayOneChoices = choices.filter { $0.recipe?.id == otherRecipeID }
      #expect(model.confirmIngredientSelectionButtonTapped(
        context: GroceryIngredientSelectionContext(
          source: .menuDay(menuID, dayOffset: 1),
          title: "Day 2",
          subtitle: "Thanksgiving",
          tripListTitle: "Thanksgiving"
        ),
        selectedIngredientLineIDs: Set(dayOneChoices.map(\.lineID)),
        mealRows: [],
        choices: dayOneChoices,
        tripByLineID: Dictionary(uniqueKeysWithValues: dayOneChoices.map { choice in
          (choice.lineID, defaultTrips[choice.line.canonicalIngredientName ?? ""] ?? .fresh)
        })
      ))
      #expect(try database.read { db in try GroceryList.fetchAll(db).map(\.title).sorted() }
        == ["Thanksgiving — Advance", "Thanksgiving — Fresh"])
    }
  }

  @Test
  func turningSplitOffAfterMovingLineAddsToSelectedListWithoutSavingSwitch() throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_730_000)
    let recipeID = SampleUUIDSequence.uuid(90_731)
    let sectionID = SampleUUIDSequence.uuid(90_732)
    let lineID = SampleUUIDSequence.uuid(90_733)
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
      $0.continuousClock = ContinuousClock()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let selectedListID = try database.write { db in
        let listID = try GroceryRepository.addList(title: "Selected", in: db, now: now,
          uuid: { SampleUUIDSequence.uuid(90_734) })
        try Recipe.insert { Recipe(id: recipeID, title: "Dinner", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: lineID, recipeID: recipeID, sectionID: sectionID,
            originalText: "1 onion", item: "onion", sortOrder: 0)
        }.execute(db)
        let menuID = SampleUUIDSequence.uuid(90_735)
        try Menu.insert { Menu(id: menuID, title: "Dinner", dayCount: 2, dateCreated: now, dateModified: now) }.execute(db)
        try MenuItem.insert {
          MenuItem(id: SampleUUIDSequence.uuid(90_736), menuID: menuID, kind: .recipe, recipeID: recipeID,
            title: "Dinner", dayOffset: 1, mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now)
        }.execute(db)
        return listID
      }
      let choices = try database.read { db in try GroceryIngredientChoiceRequest(recipeIDs: [recipeID]).fetch(db) }
      let groceryModel = GroceryLibraryModel()
      groceryModel.selectedListID = selectedListID
      let selectionModel = GroceryIngredientSelectionModel(choices: choices, fixes: .empty, planning: nil)
      selectionModel.isSplitIntoTrips = true
      selectionModel.loadTrips(["onion": .fresh])
      selectionModel.switchTrip(for: .recipe(lineID))
      #expect(selectionModel.splitAdd?.switches["onion"] == .advance)
      selectionModel.isSplitIntoTrips = false
      #expect(selectionModel.splitAdd.map { _ in false } ?? true)

      let splitAdd = selectionModel.splitAdd
      #expect(groceryModel.confirmIngredientSelectionButtonTapped(
        context: GroceryIngredientSelectionContext(source: .menu(SampleUUIDSequence.uuid(90_735)), title: "Dinner", subtitle: "Menu"),
        selectedIngredientLineIDs: [.recipe(lineID)],
        mealRows: [],
        choices: choices,
        tripByLineID: splitAdd?.tripByLineID,
        switches: splitAdd?.switches ?? [:]
      ))
      let lists = try database.read { db in try GroceryList.fetchAll(db) }
      #expect(lists.map(\.title) == ["Selected"])
      let items = try database.read { db in try GroceryItem.fetchAll(db) }
      #expect(items.count == 1)
      #expect(items.first?.groceryListID == selectedListID)
      #expect(try database.read { db in try GroceryTripAssignment.fetchAll(db).isEmpty })
    }
  }

  @Test
  func calendarRangeFreshDayPutsEarlierDishesOnAdvance() {
    let calendar = Calendar.current
    let from = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22))!
    let to = calendar.date(byAdding: .day, value: 2, to: from)!
    let earlyRecipeID = SampleUUIDSequence.uuid(90_780)
    let lateRecipeID = SampleUUIDSequence.uuid(90_781)
    let earlySectionID = SampleUUIDSequence.uuid(90_782)
    let lateSectionID = SampleUUIDSequence.uuid(90_783)
    let earlyLineID = SampleUUIDSequence.uuid(90_784)
    let lateLineID = SampleUUIDSequence.uuid(90_785)
    let early = Recipe(id: earlyRecipeID, title: "Dec 22 soup", dateCreated: from, dateModified: from)
    let late = Recipe(id: lateRecipeID, title: "Dec 24 roast", dateCreated: from, dateModified: from)
    let choices = [
      GroceryIngredientChoice(recipe: early, section: IngredientSection(id: earlySectionID, recipeID: earlyRecipeID, sortOrder: 0),
        line: IngredientLine(id: earlyLineID, recipeID: earlyRecipeID, sectionID: earlySectionID,
          originalText: "1 cup cream", item: "cream", sortOrder: 0)),
      GroceryIngredientChoice(recipe: late, section: IngredientSection(id: lateSectionID, recipeID: lateRecipeID, sortOrder: 0),
        line: IngredientLine(id: lateLineID, recipeID: lateRecipeID, sectionID: lateSectionID,
          originalText: "1 onion", item: "onion", sortOrder: 0)),
    ]
    let model = GroceryIngredientSelectionModel(
      choices: choices, fixes: .empty, planning: nil,
      calendarFrom: from, calendarTo: to, calendarNeededBy: [earlyRecipeID: 0, lateRecipeID: 2]
    )
    model.loadTrips(["cream": .fresh, "onion": .fresh])

    #expect(model.supportsFreshDay)
    #expect(model.freshDayOptions == [0, 1, 2])
    model.freshDayOffset = 1  // Wed Dec 23
    #expect(model.trip(for: .recipe(earlyLineID)) == .advance)
    #expect(model.trip(for: .recipe(lateLineID)) == .fresh)
  }

  @Test
  func thanksgivingWeekPlansSharedIngredientAcrossTrips() {
    let now = Date(timeIntervalSinceReferenceDate: 900_750_000)
    let menuID = SampleUUIDSequence.uuid(130_100)
    let menu = Menu(id: menuID, title: "Thanksgiving Week", dayCount: 5, dateCreated: now, dateModified: now)
    let recipes = (0..<4).map { index in
      Recipe(id: SampleUUIDSequence.uuid(130_110 + index), title: "Dish \(index)", dateCreated: now, dateModified: now)
    }
    let dishes = recipes.enumerated().map { index, recipe in
      MenuItem(id: SampleUUIDSequence.uuid(130_120 + index), menuID: menuID, kind: .recipe,
        recipeID: recipe.id, title: recipe.title, dayOffset: index + 1, mealSlot: .dinner,
        sortOrder: index, dateCreated: now, dateModified: now)
    }
    let choices = recipes.enumerated().map { index, recipe in
      let section = IngredientSection(id: SampleUUIDSequence.uuid(130_130 + index), recipeID: recipe.id, sortOrder: 0)
      let name = index == 0 || index == 3 ? "cream" : "onion"
      return GroceryIngredientChoice(recipe: recipe, section: section,
        line: IngredientLine(id: SampleUUIDSequence.uuid(130_140 + index), recipeID: recipe.id,
          sectionID: section.id, originalText: name, item: name, sortOrder: 0))
    }
    let steps = [0, 1, 2].map { index in
      PrepPlanStepRecord(id: SampleUUIDSequence.uuid(130_150 + index), menuID: menuID, sortOrder: index,
        session: "Ahead", task: "Prepare", sourceDish: dishes[index].id, workDayOffset: index)
    }
    let model = GroceryIngredientSelectionModel(choices: choices, fixes: .empty,
      planning: GroceryMenuTripPlanning(menu: menu, dishes: dishes, prepSteps: steps, placement: nil))
    model.isSplitIntoTrips = true
    model.loadTrips(["cream": .fresh, "onion": .fresh])

    #expect(model.freshDayOffset == 3)
    for index in 0..<3 {
      #expect(model.trip(for: choices[index].lineID) == .advance)
      #expect(model.neededDayLabel(for: choices[index].lineID) == "Needed Day \(index + 1)")
    }
    #expect(model.trip(for: choices[3].lineID) == .fresh)
    let advanceBefore = choices.filter { model.trip(for: $0.lineID) == .advance }.count
    model.freshDayOffset = 1
    #expect(choices.filter { model.trip(for: $0.lineID) == .advance }.count < advanceBefore)
  }

  @Test
  func freshDayReplacesLineTripsAndKeepsUnforcedSwitches() {
    let now = Date(timeIntervalSinceReferenceDate: 900_750_000)
    let menuID = SampleUUIDSequence.uuid(90_751)
    let pieRecipeID = SampleUUIDSequence.uuid(90_752)
    let turkeyRecipeID = SampleUUIDSequence.uuid(90_753)
    let pieDishID = SampleUUIDSequence.uuid(90_754)
    let turkeyDishID = SampleUUIDSequence.uuid(90_755)
    let pieSectionID = SampleUUIDSequence.uuid(90_756)
    let turkeySectionID = SampleUUIDSequence.uuid(90_757)
    let pieLineID = SampleUUIDSequence.uuid(90_758)
    let turkeyLineID = SampleUUIDSequence.uuid(90_759)
    let menu = Menu(id: menuID, title: "Thanksgiving", dayCount: 8, dateCreated: now, dateModified: now)
    let pie = Recipe(id: pieRecipeID, title: "Pie", dateCreated: now, dateModified: now)
    let turkey = Recipe(id: turkeyRecipeID, title: "Turkey", dateCreated: now, dateModified: now)
    let pieDish = MenuItem(id: pieDishID, menuID: menuID, kind: .recipe, recipeID: pieRecipeID,
      title: "Pie", dayOffset: 4, mealSlot: .snack, sortOrder: 0, dateCreated: now, dateModified: now)
    let turkeyDish = MenuItem(id: turkeyDishID, menuID: menuID, kind: .recipe, recipeID: turkeyRecipeID,
      title: "Turkey", dayOffset: 4, mealSlot: .dinner, sortOrder: 1, dateCreated: now, dateModified: now)
    let choices = [
      GroceryIngredientChoice(recipe: pie, section: IngredientSection(id: pieSectionID, recipeID: pieRecipeID, sortOrder: 0),
        line: IngredientLine(id: pieLineID, recipeID: pieRecipeID, sectionID: pieSectionID,
          originalText: "1 cup cream", item: "cream", sortOrder: 0)),
      GroceryIngredientChoice(recipe: turkey, section: IngredientSection(id: turkeySectionID, recipeID: turkeyRecipeID, sortOrder: 0),
        line: IngredientLine(id: turkeyLineID, recipeID: turkeyRecipeID, sectionID: turkeySectionID,
          originalText: "1 onion", item: "onion", sortOrder: 0)),
    ]
    let planning = GroceryMenuTripPlanning(
      menu: menu,
      dishes: [pieDish, turkeyDish],
      prepSteps: [PrepPlanStepRecord(id: SampleUUIDSequence.uuid(90_760), menuID: menuID, sortOrder: 0,
        session: "Day before", task: "Make pie", sourceDish: pieDishID, workDayOffset: 2)],
      placement: nil
    )
    let model = GroceryIngredientSelectionModel(choices: choices, fixes: .empty, planning: planning)
    model.loadTrips(["cream": .fresh, "onion": .advance])

    #expect(model.freshDayOffset == 3)
    #expect(model.trip(for: .recipe(pieLineID)) == .advance)
    #expect(model.neededDayLabel(for: .recipe(pieLineID)) == "Needed Day 3")
    model.switchTrip(for: .recipe(turkeyLineID))
    #expect(model.trip(for: .recipe(turkeyLineID)) == .fresh)
    #expect(model.switchedTripsByCanonicalName["onion"] == .fresh)

    model.freshDayOffset = 1
    #expect(model.trip(for: .recipe(pieLineID)) == .fresh)
    #expect(model.neededDayLabel(for: .recipe(pieLineID)) == nil)
    #expect(model.trip(for: .recipe(turkeyLineID)) == .fresh)
    #expect(model.switchedTripsByCanonicalName["onion"] == .fresh)
  }

  @Test
  func splitAddWritesSameIngredientToBothListsAndDoesNotRememberDaySwitch() throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_770_000)
    let menuID = SampleUUIDSequence.uuid(90_771)
    let earlyRecipeID = SampleUUIDSequence.uuid(90_772)
    let lateRecipeID = SampleUUIDSequence.uuid(90_773)
    let earlySectionID = SampleUUIDSequence.uuid(90_774)
    let lateSectionID = SampleUUIDSequence.uuid(90_775)
    let earlyLineIDs = [SampleUUIDSequence.uuid(90_776), SampleUUIDSequence.uuid(90_777)]
    let lateLineID = SampleUUIDSequence.uuid(90_778)
    let menu = Menu(id: menuID, title: "Make ahead", dayCount: 4, dateCreated: now, dateModified: now)
    let earlyDish = MenuItem(id: SampleUUIDSequence.uuid(90_779), menuID: menuID, kind: .recipe,
      recipeID: earlyRecipeID, title: "Pie", dayOffset: 1, mealSlot: .snack, sortOrder: 0,
      dateCreated: now, dateModified: now)
    let lateDish = MenuItem(id: SampleUUIDSequence.uuid(90_780), menuID: menuID, kind: .recipe,
      recipeID: lateRecipeID, title: "Dinner", dayOffset: 3, mealSlot: .dinner, sortOrder: 1,
      dateCreated: now, dateModified: now)
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
      $0.continuousClock = ContinuousClock()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        try Menu.insert { menu }.execute(db)
        for (id, title) in [(earlyRecipeID, "Pie"), (lateRecipeID, "Dinner")] {
          try Recipe.insert { Recipe(id: id, title: title, dateCreated: now, dateModified: now) }.execute(db)
        }
        try IngredientSection.insert { IngredientSection(id: earlySectionID, recipeID: earlyRecipeID, sortOrder: 0) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: lateSectionID, recipeID: lateRecipeID, sortOrder: 0) }.execute(db)
        for (index, lineID) in earlyLineIDs.enumerated() {
          try IngredientLine.insert {
            IngredientLine(id: lineID, recipeID: earlyRecipeID, sectionID: earlySectionID,
              originalText: "\(index + 1) cup cream", quantity: Double(index + 1), quantityText: "\(index + 1)",
              unit: "cup", item: "cream", sortOrder: index)
          }.execute(db)
        }
        try IngredientLine.insert {
          IngredientLine(id: lateLineID, recipeID: lateRecipeID, sectionID: lateSectionID,
            originalText: "1 cup cream", quantity: 1, quantityText: "1", unit: "cup", item: "cream", sortOrder: 0)
        }.execute(db)
        try MenuItem.insert { earlyDish }.execute(db)
        try MenuItem.insert { lateDish }.execute(db)
      }
      let choices = try database.read { db in
        try GroceryIngredientChoiceRequest(recipeIDs: [earlyRecipeID, lateRecipeID]).fetch(db)
      }
      let model = GroceryLibraryModel()
      let tripModel = GroceryIngredientSelectionModel(
        choices: choices,
        fixes: .empty,
        planning: GroceryMenuTripPlanning(
          menu: menu,
          dishes: [earlyDish, lateDish],
          prepSteps: [PrepPlanStepRecord(id: SampleUUIDSequence.uuid(90_781), menuID: menuID, sortOrder: 0,
            session: "Day before", task: "Make pie", sourceDish: earlyDish.id, workDayOffset: 0)],
          placement: nil
        )
      )
      tripModel.isSplitIntoTrips = true
      tripModel.loadTrips(["cream": .fresh])
      tripModel.switchTrip(for: .recipe(earlyLineIDs[0]))
      #expect(tripModel.trip(for: .recipe(earlyLineIDs[0])) == .fresh)
      #expect(tripModel.switchedTripsByCanonicalName.isEmpty)
      let splitAdd = tripModel.splitAdd
      #expect(model.confirmIngredientSelectionButtonTapped(
        context: GroceryIngredientSelectionContext(source: .menu(menuID), title: "Make ahead", subtitle: "Menu"),
        selectedIngredientLineIDs: Set(choices.map(\.lineID)),
        mealRows: [],
        choices: choices,
        tripByLineID: splitAdd?.tripByLineID,
        switches: splitAdd?.switches ?? [:]
      ))

      let lists = try database.read { db in try GroceryList.fetchAll(db) }
      #expect(lists.map(\.title).sorted() == ["Make ahead — Advance", "Make ahead — Fresh"])
      let items = try database.read { db in try GroceryItem.fetchAll(db) }
      #expect(items.count == 2)
      #expect(Set(items.map(\.groceryListID)).count == 2)
      #expect(try database.read { db in try GroceryTripAssignment.fetchAll(db).isEmpty })
    }
  }

  @Test
  func pantryStapleNamesExcludesRemindMeItems() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_800_000)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try PantryItem.insert {
          PantryItem(id: SampleUUIDSequence.uuid(90_801), title: "Olive oil", isUnlimited: true,
            sortOrder: 0, dateCreated: now, dateModified: now)
        }.execute(db)
        try PantryItem.insert {
          PantryItem(id: SampleUUIDSequence.uuid(90_802), title: "Butter", isUnlimited: false,
            thresholdQuantity: 1, thresholdUnit: "cup", sortOrder: 1, dateCreated: now, dateModified: now)
        }.execute(db)
      }
      let model = GroceryLibraryModel()
      try await model.$pantryItems.load()
      #expect(model.pantryStapleNames == ["Olive oil"])
    }
  }

  @Test
  func selectingAndMovingItemsEndsSelectionAndChangingListsClearsIt() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_810_000)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let (sourceListID, destinationListID, itemIDs) = try await database.write { db in
        let sourceListID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { SampleUUIDSequence.uuid(90_810) })
        let destinationListID = try GroceryRepository.addList(
          title: "Fresh", in: db, now: now, uuid: { SampleUUIDSequence.uuid(90_811) }
        )
        let itemIDs = [SampleUUIDSequence.uuid(90_812), SampleUUIDSequence.uuid(90_813)]
        for (index, itemID) in itemIDs.enumerated() {
          try GroceryItem.insert {
            GroceryItem(id: itemID, groceryListID: sourceListID, title: "Item \(index)", sortOrder: index,
              dateCreated: now, dateModified: now)
          }.execute(db)
        }
        return (sourceListID, destinationListID, itemIDs)
      }

      let model = GroceryLibraryModel()
      model.selectedListID = sourceListID
      model.selectItemsButtonTapped()
      model.toggleItemSelection(itemID: itemIDs[0])
      model.toggleItemSelection(itemID: itemIDs[1])
      #expect(model.selectedItemIDs == Set(itemIDs))
      model.moveSelectedItemsButtonTapped(toListID: destinationListID)
      #expect(!model.isSelectingItems)
      #expect(model.selectedItemIDs.isEmpty)
      #expect(try await database.read { db in
        try GroceryItem.where { $0.groceryListID.eq(destinationListID) }.fetchAll(db).map(\.id).sorted {
          $0.uuidString < $1.uuidString
        }
      } == itemIDs.sorted { $0.uuidString < $1.uuidString })

      model.selectItemsButtonTapped()
      model.toggleItemSelection(itemID: itemIDs[0])
      model.selectedListID = destinationListID
      #expect(!model.isSelectingItems)
      #expect(model.selectedItemIDs.isEmpty)
    }
  }
}

extension GroceryTripModelTests {
  @Test
  func calendarRangeClampsAndReloadsDates() async throws {
    let calendar = Calendar.current
    func day(_ month: Int, _ day: Int) -> Date {
      calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }
    try await withDependencies {
      try $0.bootstrapDatabase()
    } operation: {
      let groceries = GroceryLibraryModel()
      await groceries.selectCalendarRangeButtonTapped(from: day(12, 19), to: day(12, 19)).value
      let range = try #require(groceries.calendarRange)
      await range.toChanged(calendar.date(from: DateComponents(year: 2027, month: 2, day: 1))!).value
      #expect(range.to == calendar.date(byAdding: .day, value: 30, to: day(12, 19)))
      #expect(range.presentation.context.source == .calendarRange(from: range.from, to: range.to))
      let next = calendar.date(byAdding: .day, value: 40, to: day(12, 19))!
      await range.fromChanged(next).value
      #expect(range.to == next)
      #expect(range.presentation.context.source == .calendarRange(from: next, to: next))
    }
  }

  @Test
  func rangeAddsLooseAndPlacedDishesWithoutRepeatingCoveredRecipe() async throws {
    let calendar = Calendar.current
    let day: @Sendable (Int) -> Date = { day in
      calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }
    let recipe = SampleUUIDSequence.uuid(94_000)
    let menuRecipe = SampleUUIDSequence.uuid(94_001)
    let line = SampleUUIDSequence.uuid(94_002)
    let menuLine = SampleUUIDSequence.uuid(94_003)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = day(19)
      $0.uuid = .incrementing
      $0.continuousClock = ContinuousClock()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let covered = try await database.write { db -> MealPlanItem.ID in
        var ids = SampleUUIDSequence(start: 94_100)
        for (recipeID, sectionID, lineID, title) in [
          (recipe, ids.next(), line, "Soup"), (menuRecipe, ids.next(), menuLine, "Roast"),
        ] {
          try Recipe.insert { Recipe(id: recipeID, title: title, dateCreated: day(19), dateModified: day(19)) }.execute(db)
          try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
          try IngredientLine.insert {
            IngredientLine(id: lineID, recipeID: recipeID, sectionID: sectionID,
              originalText: title, item: title, sortOrder: 0)
          }.execute(db)
        }
        let first = try MealCalendarRepository.addRecipeItem(recipeID: recipe, on: day(22), mealSlot: .dinner,
          notes: nil, in: db, now: day(19), uuid: { ids.next() })
        _ = try MealCalendarRepository.addRecipeItem(recipeID: recipe, on: day(23), mealSlot: .dinner,
          notes: nil, in: db, now: day(19), uuid: { ids.next() })
        let menu = try MenuRepository.addMenu(title: "Christmas", notes: nil, dayCount: 2,
          in: db, now: day(19), uuid: { ids.next() })
        _ = try MenuRepository.addRecipeItem(menuID: menu, recipeID: menuRecipe, dayOffset: 0,
          mealSlot: .dinner, notes: nil, in: db, now: day(19), uuid: { ids.next() })
        _ = try MenuRepository.placeMenu(menuID: menu, startDate: day(24), in: db, now: day(19), uuid: { ids.next() })
        let list = try GroceryRepository.addList(title: "Existing", in: db, now: day(19), uuid: { ids.next() })
        let row = try #require(try MealCalendarRequest().fetch(db).first { $0.item.id == first })
        try GroceryRepository.addMealPlanRows([row], groceryListID: list, in: db, now: day(19), uuid: { ids.next() })
        return first
      }
      let model = GroceryLibraryModel()
      let presentation = try await model.calendarRangePresentation(from: day(19), to: day(27))
      #expect(presentation.calendarRows.contains { !$0.isFromMenu && $0.item.scheduledDate == day(22) })
      #expect(presentation.calendarRows.contains { $0.isFromMenu && $0.item.scheduledDate == day(24) })
      let coveredRow = try #require(presentation.calendarRows.first { $0.item.id == covered })
      #expect(!(presentation.coverage[coveredRow.id] ?? []).isEmpty)
      let selected = GroceryCalendarSelection.initialLines(
        choices: presentation.choices, rows: presentation.calendarRows, coverage: presentation.coverage,
        pantryStaples: [], fixes: model.ingredientFixes
      )
      let selections = GroceryCalendarSelection.linesByRow(
        rows: presentation.calendarRows, choices: presentation.choices, coverage: presentation.coverage,
        selected: selected, coveredSelections: [:]
      )
      #expect(selections[coveredRow.id]?.isEmpty == true)
      let uncovered = try #require(presentation.calendarRows.first {
        $0.item.recipeID == recipe && $0.id != coveredRow.id
      })
      #expect(selections[uncovered.id] == [.recipe(line)])
      var context = presentation.context
      context.tripListTitle = "Christmas"
      let trips = GroceryIngredientSelectionModel(choices: presentation.choices, fixes: model.ingredientFixes,
        planning: nil, calendarFrom: day(19), calendarTo: day(27), calendarNeededBy: presentation.neededBy,
        noteNeededBy: presentation.noteNeededBy, rows: presentation.calendarRows)
      trips.isSplitIntoTrips = true
      trips.loadTrips(["soup": .fresh, "roast": .fresh])
      trips.freshDayOffset = 6 // December 25, after both dishes.
      #expect(trips.trip(for: .recipe(menuLine)) == .advance)
      trips.freshDayOffset = 4 // December 23, relative to December 19.
      #expect(trips.trip(for: .recipe(line)) == .advance)
      #expect(trips.trip(for: .recipe(menuLine)) == .fresh)
      let split = try #require(trips.splitAdd)
      #expect(model.confirmIngredientSelectionButtonTapped(
        context: context, selectedIngredientLineIDs: [.recipe(line), .recipe(menuLine)], mealRows: presentation.calendarRows,
        choices: presentation.choices, tripByLineID: split.tripByLineID, calendarSelections: selections
      ))
      let sources = try await database.read { db in try GroceryItemSource.fetchAll(db) }
      #expect(sources.filter { $0.mealPlanItemID == covered }.count == 1)
      #expect(sources.contains { $0.origin == .menuPlacement })
      #expect(sources.contains { $0.origin == .calendarItem && $0.mealPlanItemID != covered })
      let lists = try await database.read { db in try GroceryList.fetchAll(db) }
      #expect(lists.contains { $0.title == "Christmas — Advance" })
      #expect(lists.contains { $0.title == "Christmas — Fresh" })
      let advance = try #require(lists.first { $0.title == "Christmas — Advance" })
      let fresh = try #require(lists.first { $0.title == "Christmas — Fresh" })
      let items = try await database.read { db in try GroceryItem.fetchAll(db) }
      let listByItem = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.groceryListID) })
      #expect(sources.contains { $0.origin == .calendarItem && $0.mealPlanItemID != covered && listByItem[$0.groceryItemID] == advance.id })
      #expect(sources.contains { $0.origin == .menuPlacement && listByItem[$0.groceryItemID] == fresh.id })
      let later = try await model.calendarRangePresentation(from: day(22), to: day(28))
      let menuRow = try #require(later.calendarRows.first { $0.isFromMenu && $0.item.scheduledDate == day(24) })
      #expect(!(later.coverage[menuRow.id] ?? []).isEmpty)
      let laterSelected = GroceryCalendarSelection.initialLines(choices: later.choices, rows: later.calendarRows,
        coverage: later.coverage, pantryStaples: [], fixes: model.ingredientFixes)
      let laterSelections = GroceryCalendarSelection.linesByRow(rows: later.calendarRows, choices: later.choices,
        coverage: later.coverage, selected: laterSelected, coveredSelections: [:])
      #expect(laterSelections[menuRow.id]?.isEmpty == true)
    }
  }
}
