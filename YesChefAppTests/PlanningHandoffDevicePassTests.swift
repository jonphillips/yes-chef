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
      try await database.write { db in
        let rows = try GroceryCalendarRange.rows(from: day, to: day, in: db)
        let row = try #require(rows.first { $0.displayTitle == "Roast broccolini" })
        #expect(try NoteIngredientRepository.lines(for: .mealPlan(row.item.id), in: db).map(\.originalText)
          == ["1 bunch broccolini", "1/4 cup sliced almonds"])
        let listID = try GroceryRepository.ensureDefaultList(in: db, now: day, uuid: { UUID() })
        _ = try GroceryRepository.addMealPlanRows(rows, groceryListID: listID, in: db, now: day, uuid: { UUID() })
        let items = try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchAll(db)
        let sources = try GroceryItemSource.fetchAll(db).filter { items.map(\.id).contains($0.groceryItemID) }
        #expect(items.count == 2)
        #expect(items.contains { $0.title.localizedCaseInsensitiveContains("broccolini") })
        #expect(items.contains { $0.title.localizedCaseInsensitiveContains("almond") })
        #expect(sources.count == 2)
        #expect(sources.allSatisfy { $0.sourceTitle == "Roast broccolini" })
        let source = try #require(sources.first)
        try GroceryRepository.deleteContribution(containingSourceID: source.id, in: db, now: day)
        #expect(try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchAll(db).isEmpty)
      }
    }
  }
}
