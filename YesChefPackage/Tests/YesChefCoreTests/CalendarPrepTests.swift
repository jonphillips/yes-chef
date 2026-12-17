import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

struct CalendarPrepTests {
  @Test func replacementPreservesIdentityAndOutsideScope() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
    let database = try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase(path: path)
      return dependencies.defaultDatabase
    }
    let day = Calendar.current.startOfDay(for: .now)
    let otherDay = PlanningHandoffParser.date(offset: 2, from: day)
    let first = UUID()
    let other = UUID()
    try database.write { db in
      try CalendarPrepStepRecord.insert {
        CalendarPrepStepRecord(id: first, workDate: day, sortOrder: 0, session: "Morning", task: "Chop", completedAt: day)
      }.execute(db)
      try CalendarPrepStepRecord.insert {
        CalendarPrepStepRecord(id: other, workDate: otherDay, sortOrder: 0, session: "Morning", task: "Bake")
      }.execute(db)
      try CalendarPrepRepository.replace([CalendarPrepStep(workDate: day, session: "Morning", task: "Chop")],
        from: day, to: day, looseItemIDs: [], in: db, uuid: { UUID() })
      #expect(try CalendarPrepStepRecord.find(first).fetchOne(db)?.completedAt == day)
      #expect(try CalendarPrepStepRecord.find(other).fetchOne(db) != nil)
      #expect(throws: CalendarPrepError.missingWorkDate) {
        try CalendarPrepRepository.create(.init(workDate: nil, session: "Any", task: "Wait"), in: db, uuid: { UUID() })
      }
    }
    try database.close()
  }

  @Test func menuDayPlanningReturnResolvesRecipeAndScopesPrep() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
    let database = try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase(path: path)
      return dependencies.defaultDatabase
    }
    let now = Date.now
    let menuID = UUID()
    let recipeID = UUID()
    try database.write { db in
      try Menu.insert { Menu(id: menuID, title: "Holiday", dayCount: 3, dateCreated: now, dateModified: now) }.execute(db)
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
      let handoff = AIHandoff(id: UUID(), sourceType: .menu, sourceID: menuID, taskType: .planning,
        dayOffset: 1, createdAt: now, exportedPrompt: "")
      let result = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff, result: """
        YC-DISHES:
        Recipe: soup
        Day 1 - Dinner

        YC-PREP:
        Day 1 · Morning:
        - Make stock → Soup
        """, in: db)
      guard case let .planningItems(_, items) = result.review else {
        Issue.record("Expected planning review")
        return
      }
      #expect(items.count == 2)
      guard case let .planningDishes(dishes) = items[0], case let .menuPrepPlan(prep) = items[1] else {
        Issue.record("Expected dishes and prep")
        return
      }
      #expect(dishes.dishes.first?.recipeID == recipeID)
      #expect(prep.scopedDayOffset == 1)
      #expect(prep.plan.steps.first?.workDayOffset == 1)
    }
    try database.close()
  }

  @Test func planningDishesRejectOutsideDays() {
    let (dishes, unparsed) = PlanningHandoffParser.dishes("Note: Soup\nDay 4 - Dinner", dayCount: 3, recipes: [])
    #expect(dishes.isEmpty)
    #expect(unparsed.count == 1)
  }
}
