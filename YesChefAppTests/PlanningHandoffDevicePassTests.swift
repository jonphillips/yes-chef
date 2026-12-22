import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct PlanningHandoffDevicePassTests {
  @Test
  func calendarPlanningReturnAcceptsDishesOnTheirDates() async throws {
    let calendar = Calendar.current
    let from = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22)))
    let to = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = from
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let handoffID = UUID()
      let review = try await database.write { db in
        try AIHandoffRepository.create(AIHandoff(id: handoffID, sourceType: .calendarRange, sourceID: handoffID,
          taskType: .planning, rangeStart: from, rangeEnd: to, createdAt: from, exportedPrompt: ""), in: db)
        return try AIHandoffIntentImport.stageReview(handoffID: handoffID, result: """
          YC-HANDOFF: \(handoffID.uuidString)
          YC-DISHES:
          Note: Soup
          Day 1 - Dinner

          Note: Salad
          Day 3 - Lunch

          YC-PREP:
          Day 2 · Morning:
          - Chop vegetables
          """, in: db, now: from)
      }
      let coordinator = HandoffReviewCoordinator()
      let items = coordinator.reviewItems(for: review)
      #expect(items.count == 3)
      for item in items { try await item.commit(item.unmodifiedApprovedText) }
      let dishes = try await database.read { db in try MealPlanItem.fetchAll(db) }
      #expect(dishes.contains { $0.title == "Soup" && $0.scheduledDate == from && $0.mealSlot == .dinner })
      let dec24 = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24)))
      #expect(dishes.contains { $0.title == "Salad" && $0.scheduledDate == dec24 && $0.mealSlot == .lunch })
    }
  }

  @Test
  func menuPlanningReturnAddsDishesAndPrep() async throws {
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_000_000))
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = day
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let menuID = UUID(), handoffID = UUID()
      let review = try await database.write { db in
        try Menu.insert { Menu(id: menuID, title: "Christmas", dayCount: 2, dateCreated: day, dateModified: day) }.execute(db)
        try AIHandoffRepository.create(AIHandoff(id: handoffID, sourceType: .menu, sourceID: menuID,
          taskType: .planning, createdAt: day, exportedPrompt: ""), in: db)
        return try AIHandoffIntentImport.stageReview(handoffID: handoffID, result: """
          YC-HANDOFF: \(handoffID.uuidString)
          YC-DISHES:
          Note: Soup
          Day 1 - Dinner
          YC-PREP:
          Day 1 · Morning:
          - Chop vegetables
          """, in: db, now: day)
      }
      let coordinator = HandoffReviewCoordinator()
      let items = coordinator.reviewItems(for: review)
      #expect(items.count == 2)
      for item in items { try await item.commit(item.unmodifiedApprovedText) }
      try await database.read { db in
        let dishes = try MenuItem.fetchAll(db)
        let steps = try PrepPlanStepRecord.fetchAll(db)
        #expect(dishes.contains { $0.menuID == menuID && $0.title == "Soup" })
        #expect(steps.contains { $0.menuID == menuID && $0.task == "Chop vegetables" })
      }
    }
  }

  @Test
  func acceptedNoteShopsBothLinesAndRemovesTheirContribution() async throws {
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_000_000))
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = day
      $0.uuid = .incrementing
      $0.continuousClock = ContinuousClock()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let handoffID = UUID()
      let review = try await database.write { db in
        let handoff = AIHandoff(id: handoffID, sourceType: .calendarRange, sourceID: handoffID,
          taskType: .planning, rangeStart: day, rangeEnd: day, createdAt: day, exportedPrompt: "")
        try AIHandoffRepository.create(handoff, in: db)
        return try AIHandoffIntentImport.stageReview(handoffID: handoffID, result: """
          YC-HANDOFF: \(handoffID.uuidString)
          YC-DISHES:
          Note: Roast broccolini
          Day 1 - Dinner
          Shop: 1 bunch broccolini
          Shop: 1/4 cup sliced almonds
          """, in: db, now: day)
      }
      guard case let .planningItems(_, reviews) = review,
        case let .planningDishes(dishes)? = reviews.first else {
        Issue.record("Expected the calendar dish review")
        return
      }
      let coordinator = HandoffReviewCoordinator()
      let item = try #require(coordinator.planningDishReviewItems(dishes).first)
      try await item.commit(item.unmodifiedApprovedText)
      let manualID = try await database.write { db in
        let rows = try GroceryCalendarRange.rows(from: day, to: day, in: db)
        let row = try #require(rows.first { $0.displayTitle == "Roast broccolini" })
        #expect(try NoteIngredientRepository.lines(for: .mealPlan(row.item.id), in: db).map(\.originalText)
          == ["1 bunch broccolini", "1/4 cup sliced almonds"])
        let id = try MealCalendarRepository.addNoteItem(title: "Manual vegetables", notes: nil, on: day,
          mealSlot: .dinner, in: db, now: day, uuid: { UUID() })
        try NoteIngredientRepository.save("1 bunch broccolini\n1/4 cup sliced almonds", for: .mealPlan(id), in: db, uuid: { UUID() })
        return id
      }
      let groceries = GroceryLibraryModel()
      await groceries.selectCalendarRangeButtonTapped(from: day, to: day).value
      let presentation = try #require(groceries.calendarRange?.presentation)
      let selected = GroceryCalendarSelection.initialLines(choices: presentation.choices, rows: presentation.calendarRows,
        coverage: presentation.coverage, pantryStaples: [], fixes: groceries.ingredientFixes)
      let selections = GroceryCalendarSelection.linesByRow(rows: presentation.calendarRows, choices: presentation.choices,
        coverage: presentation.coverage, selected: selected, coveredSelections: [:])
      #expect(presentation.choices.count == 4)
      #expect(groceries.confirmIngredientSelectionButtonTapped(context: presentation.context,
        selectedIngredientLineIDs: selected, mealRows: presentation.calendarRows, choices: presentation.choices,
        calendarSelections: selections))
      let groceryItems = try await database.read { db in try GroceryItem.fetchAll(db) }
      #expect(groceryItems.contains { $0.title.localizedCaseInsensitiveContains("broccolini") })
      #expect(groceryItems.contains { $0.title.localizedCaseInsensitiveContains("almond") })
      let sources = try await database.read { db in try GroceryItemSource.fetchAll(db) }
      #expect(sources.filter { $0.sourceTitle == "Roast broccolini" }.count == 2)
      let manual = sources.filter { $0.mealPlanItemID == manualID && $0.sourceTitle == "Manual vegetables" }
      #expect(manual.count == 2)
      groceries.deleteContributionButtonTapped(sourceID: try #require(manual.first).id)
      let remaining = try await database.read { db in try GroceryItemSource.fetchAll(db) }
      #expect(!remaining.contains { $0.mealPlanItemID == manualID })
      #expect(remaining.filter { $0.sourceTitle == "Roast broccolini" }.count == 2)
    }
  }
}
