import Dependencies
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

struct CalendarPrepTests {
  @Test func movingStepAppendsToNewDayAndPreservesCompletion() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
    let database = try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.guardedBootstrap(path: path)
      return dependencies.defaultDatabase
    }
    let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 20)))
    let later = PlanningHandoffParser.date(offset: 3, from: day)
    let moved = UUID()
    let first = UUID()
    let second = UUID()
    let remaining = UUID()
    try database.write { db in
      for step in [
        CalendarPrepStepRecord(id: first, workDate: day, sortOrder: 0, session: "Day of", task: "First"),
        CalendarPrepStepRecord(id: second, workDate: day, sortOrder: 3, session: "Day of", task: "Second"),
        CalendarPrepStepRecord(id: moved, workDate: later, sortOrder: 0, session: "Day of", task: "Moved", completedAt: later),
        CalendarPrepStepRecord(id: remaining, workDate: later, sortOrder: 1, session: "Day of", task: "Remaining"),
      ] { try CalendarPrepStepRecord.insert { step }.execute(db) }
      try CalendarPrepRepository.update(id: moved, draft: .init(workDate: day, session: "Day of", task: "Moved"), in: db)
      let result = try #require(try CalendarPrepStepRecord.find(moved).fetchOne(db))
      #expect(result.workDate == day)
      #expect(result.sortOrder == 4)
      #expect(result.completedAt == later)
      #expect(try CalendarPrepStepRecord.fetchAll(db).filter { $0.workDate == later }.map(\.id) == [remaining])
      #expect(try CalendarPrepStepRecord.find(remaining).fetchOne(db)?.sortOrder == 1)
      #expect(try CalendarPrepStepRecord.find(first).fetchOne(db)?.sortOrder == 0)
      #expect(try CalendarPrepStepRecord.find(second).fetchOne(db)?.sortOrder == 3)
      #expect(throws: CalendarPrepError.missingWorkDate) {
        try CalendarPrepRepository.update(id: moved, draft: .init(workDate: nil, session: "Day of", task: "Moved"), in: db)
      }
      #expect(try CalendarPrepStepRecord.find(moved).fetchOne(db) == result)
    }
    try database.close()
  }

  @Test func replacementPreservesIdentityAndOutsideScope() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite").path
    let database = try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.guardedBootstrap(path: path)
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
      try dependencies.guardedBootstrap(path: path)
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
        Day 2 - Dinner

        YC-PREP:
        Day 2 · Morning:
        - Make stock → Soup
        """, in: db)
      guard case let .planningItems(_, items) = result.review else {
        Issue.record("Expected planning review")
        return
      }
      #expect(items.count == 2)
      guard case let .menuComplement(dishes) = items[0], case let .menuPrepPlan(prep) = items[1] else {
        Issue.record("Expected dishes and prep")
        return
      }
      #expect(dishes.plan.items.first?.kind == .recipe)
      #expect(dishes.plan.items.first?.title == "Soup")
      #expect(dishes.plan.items.first?.dayOffset == 1)
      #expect(dishes.unparsedBlocks.isEmpty)
      #expect(prep.scopedDayOffset == 1)
      #expect(prep.plan.steps.first?.workDayOffset == 1)
    }
    try database.close()
  }

  @Test func getAheadTakesFlexibleStepsOnlyFromMenusStillRunningOrUpcoming() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23))!
    let now = day
    let past = Menu(id: UUID(), title: "Last week", dayCount: 2, dateCreated: now, dateModified: now)
    let coming = Menu(id: UUID(), title: "Christmas", dayCount: 2, dateCreated: now, dateModified: now)
    let placements = [
      MenuPlacement(id: UUID(), menuID: past.id, startDate: calendar.date(byAdding: .day, value: -5, to: day)!,
        dateCreated: now, dateModified: now),
      MenuPlacement(id: UUID(), menuID: coming.id, startDate: calendar.date(byAdding: .day, value: 2, to: day)!,
        dateCreated: now, dateModified: now),
    ]
    let steps = [
      PrepPlanStepRecord(id: UUID(), menuID: past.id, sortOrder: 0, session: "Any time", task: "Old flexible"),
      PrepPlanStepRecord(id: UUID(), menuID: coming.id, sortOrder: 0, session: "Any time", task: "New flexible"),
    ]
    let sections = CalendarPrepLayout.make(from: day, to: day, calendarSteps: [], menuSteps: steps, menus: [past, coming],
      placements: placements, dishes: [], calendar: calendar)
    let ahead = sections.first { $0.id == "ahead" }
    let tasks = ahead?.groups.flatMap(\.entries).compactMap { entry -> String? in
      if case let .menu(step, _, _) = entry.source { return step.task }
      return nil
    }
    #expect(tasks == ["New flexible"])
  }

  @Test func planningDishesRejectOutsideDays() {
    let (dishes, unparsed) = PlanningHandoffParser.dishes("Note: Soup\nDay 4 - Dinner", dayCount: 3, recipes: [])
    #expect(dishes.isEmpty)
    #expect(unparsed.count == 1)
  }
}
